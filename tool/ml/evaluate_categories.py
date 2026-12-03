"""
Skrip evaluasi menyeluruh untuk menguji model `batik_embedder.tflite` +
`batik_embeddings.json` menggunakan ambang dan pemetaan linear yang identik
dengan `lib/core/config/scan_thresholds_config.dart`.
"""

import glob
import json
import os

os.environ['TF_CPP_MIN_LOG_LEVEL'] = '3'

import numpy as np
from PIL import Image, ImageDraw, ImageOps
import tensorflow as tf

BASE_DIR = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
EMBEDDER_TFLITE = os.path.join(BASE_DIR, 'assets', 'models', 'batik_embedder.tflite')
EMBEDDINGS_JSON = os.path.join(BASE_DIR, 'assets', 'models', 'batik_embeddings.json')

# Konstanta identik dengan lib/core/config/scan_thresholds_config.dart
TOP_K_REFS = 2
RAW_MIN = 0.050
RAW_NOT_BATIK = 0.225
RAW_UNCERTAIN = 0.290
RAW_MAX = 0.550


def map_linear(raw: float) -> float:
    if raw < RAW_NOT_BATIK:
        t = max(0.0, min(1.0, (raw - RAW_MIN) / (RAW_NOT_BATIK - RAW_MIN)))
        return t * 0.294
    if raw <= RAW_UNCERTAIN:
        t = max(0.0, min(1.0, (raw - RAW_NOT_BATIK) / (RAW_UNCERTAIN - RAW_NOT_BATIK)))
        return 0.300 + t * (0.500 - 0.300)
    t = max(0.0, min(1.0, (raw - RAW_UNCERTAIN) / (RAW_MAX - RAW_UNCERTAIN)))
    return 0.510 + t * (1.0 - 0.510)


def categorize(mapped: float) -> str:
    pct = round(mapped * 100)
    if pct < 30:
        return 'Bukan Batik'
    if pct <= 50:
        return 'Belum Yakin'
    return 'Batik Dataset'


def l2_norm(v: np.ndarray) -> np.ndarray:
    n = float(np.linalg.norm(v))
    return v / n if n > 1e-12 else v


def main() -> None:
    with open(EMBEDDINGS_JSON, 'r', encoding='utf-8') as f:
        data = json.load(f)

    mean_vec = np.array(data['mean'], dtype=np.float32)
    pc0_vec = np.array(data['pc0'], dtype=np.float32)
    labels = data['labels']
    motifs_refs = {
        lbl: [(item['file'], np.array(item['embedding'], dtype=np.float32)) for item in items]
        for lbl, items in data['motifs'].items()
    }

    interp = tf.lite.Interpreter(model_path=EMBEDDER_TFLITE)
    interp.allocate_tensors()
    in_idx = interp.get_input_details()[0]['index']
    out_idx = interp.get_output_details()[0]['index']

    def infer_image(pil_img: Image.Image, exclude_file: str | None = None, exclude_label: str | None = None):
        im = ImageOps.exif_transpose(pil_img).convert('RGB').resize((224, 224), Image.Resampling.BILINEAR)
        arr = np.expand_dims(np.asarray(im, dtype=np.float32), axis=0)
        interp.set_tensor(in_idx, arr)
        interp.invoke()
        raw_emb = l2_norm(interp.get_tensor(out_idx)[0].copy())
        v = raw_emb - mean_vec
        v = v - float(np.dot(v, pc0_vec)) * pc0_vec
        q = l2_norm(v)

        ranking = []
        for lbl in labels:
            if lbl == exclude_label:
                continue
            sims = sorted(
                [float(np.dot(q, r)) for fn, r in motifs_refs[lbl] if fn != exclude_file],
                reverse=True,
            )
            k_use = min(TOP_K_REFS, len(sims))
            avg_sim = sum(sims[:k_use]) / k_use
            mapped = map_linear(avg_sim)
            ranking.append((lbl, avg_sim, mapped, round(mapped * 100)))
        ranking.sort(key=lambda x: x[1], reverse=True)
        top1 = ranking[0]
        return top1[0], top1[1], top1[2], top1[3], categorize(top1[2]), ranking[:5]

    # Kumpulkan kasus uji sesuai permintaan
    xs, ys = np.meshgrid(np.arange(224), np.arange(224))
    cases = []

    # 1. Tekstur bergaris (seperti screenshot)
    for freq, ang, nm in [
        (0.30, 0, 'Tekstur Garis Horizontal'),
        (0.50, 90, 'Tekstur Garis Vertikal'),
        (0.25, 45, 'Tekstur Garis Diagonal'),
        (0.18, 15, 'Tekstur Garis Miring'),
    ]:
        rad = np.deg2rad(ang)
        coord = xs * np.cos(rad) + ys * np.sin(rad)
        pat = ((np.sin(coord * freq) * 0.5 + 0.5) * 160 + 45).astype(np.uint8)
        cases.append((nm, 'Bukan Batik', Image.fromarray(np.stack([pat, (pat * 0.92).astype(np.uint8), (pat * 0.85).astype(np.uint8)], axis=-1)), None, None))

    # 2. Wajah / Ilustrasi orang
    im_face = Image.new('RGB', (224, 224), (210, 205, 198))
    drf = ImageDraw.Draw(im_face)
    drf.ellipse((62, 35, 162, 175), fill=(215, 170, 140))
    drf.ellipse((85, 85, 98, 95), fill=(40, 30, 25))
    drf.ellipse((126, 85, 139, 95), fill=(40, 30, 25))
    drf.arc((92, 125, 132, 148), 0, 180, fill=(160, 75, 75), width=3)
    cases.append(('Wajah (Sintetis)', 'Bukan Batik', im_face, None, None))
    hero_path = os.path.join(BASE_DIR, 'assets', 'images', 'hero_sekar.webp')
    if os.path.exists(hero_path):
        cases.append(('Ilustrasi Orang (hero_sekar)', 'Bukan Batik', Image.open(hero_path), None, None))

    # 3. Dinding & Kain Polos
    rng = np.random.default_rng(42)
    for nm, col in [
        ('Dinding Abu-abu', (180, 178, 172)),
        ('Kain Polos Putih', (245, 245, 242)),
        ('Kain Polos Coklat', (110, 75, 48)),
    ]:
        arr = np.clip(np.array(col, dtype=np.float32) + rng.normal(0, 4, (224, 224, 3)), 0, 255).astype(np.uint8)
        cases.append((nm, 'Bukan Batik', Image.fromarray(arr), None, None))

    # 4. Bunga
    bunga_path = os.path.join(BASE_DIR, 'assets', 'images', 'bunga_1.webp')
    if os.path.exists(bunga_path):
        cases.append(('Bunga (bunga_1.webp)', 'Bukan Batik', Image.open(bunga_path), None, None))

    # 5. Kotak-kotak
    plaid = (((xs // 24) % 2 == 0).astype(int) * 70 + ((ys // 24) % 2 == 0).astype(int) * 70 + 60).astype(np.uint8)
    cases.append(('Kain Kotak-kotak', 'Bukan Batik', Image.fromarray(np.stack([plaid, plaid, 255 - plaid // 2], axis=-1)), None, None))

    # 6. Tenun
    arr_tenun = np.zeros((224, 224, 3), dtype=np.uint8)
    for y in range(224):
        band = (y // 28) % 3
        base = [(130, 30, 30), (30, 50, 110), (200, 160, 70)][band]
        for x in range(224):
            d = abs((x % 24) - 12) + abs((y % 28) - 14)
            arr_tenun[y, x] = (230, 220, 200) if d < 6 else base
    cases.append(('Tenun Ikat (Sintetis)', 'Bukan Batik', Image.fromarray(arr_tenun), None, None))

    # 7. Batik di luar dataset (simulasi: motif di-hold-out dari referensi)
    for sample_lbl, sample_file in [
        ('batik_betawi', 'betawi_cover.webp'),
        ('batik_liong', 'liong_cover.webp'),
        ('batik_parang', 'parang_cover.webp'),
    ]:
        p = os.path.join(BASE_DIR, 'assets', 'images', 'batik', sample_file)
        if os.path.exists(p):
            cases.append((f'Batik Luar Dataset ({sample_lbl})', 'Belum Yakin', Image.open(p), None, sample_lbl))

    # 8. Batik dalam dataset (Leave-One-Out dan Cover terpisah dari ../Gambar-Batik/)
    for sample_lbl, sample_file in [
        ('batik_mega_mendung', 'mega_mendung_gal_1.webp'),
        ('batik_kawung', 'kawung_gal_1.webp'),
        ('batik_singa_barong', 'singa_barong_gal_1.webp'),
        ('batik_sidomukti', 'sidomukti_gal_1.webp'),
        ('batik_tuntrum', 'tuntrum_gal_1.webp'),
    ]:
        p = os.path.join(BASE_DIR, 'assets', 'images', 'batik', sample_file)
        if os.path.exists(p):
            cases.append((f'Batik Dataset LOO ({sample_file})', 'Batik Dataset', Image.open(p), sample_file, None))

    gb_dir = os.path.abspath(os.path.join(BASE_DIR, '..', 'Gambar-Batik'))
    for jname in ['Batik-Mega-Mendung.jpeg', 'Batik-SidoMulyo.jpeg', 'Batik-Singa-Barong.jpeg', 'Batik-Parang.jpeg']:
        jp = os.path.join(gb_dir, jname)
        if os.path.exists(jp):
            cases.append((f'Batik Cover ({jname})', 'Batik Dataset', Image.open(jp), None, None))

    print(f"{'Sampel Uji':38s} | {'Target':14s} | {'Skor Mentah':11s} | {'Akhir':6s} | {'Kategori':14s} | {'Top-1 Motif'}")
    print('-' * 115)
    for nm, expected, im, excl_f, excl_l in cases:
        lbl, raw, mapped, pct, cat, top5 = infer_image(im, exclude_file=excl_f, exclude_label=excl_l)
        # Verifikasi konsistensi peringkat 1 >= peringkat 2..5
        assert all(top5[0][3] >= r[3] for r in top5[1:]), 'Inkonsistensi peringkat!'
        status = 'OK' if cat == expected else 'GAGAL'
        print(f'{nm:38s} | {expected:14s} | {raw:11.4f} | {pct:4d}% | {cat:14s} | {lbl} [{status}]')


if __name__ == '__main__':
    main()
