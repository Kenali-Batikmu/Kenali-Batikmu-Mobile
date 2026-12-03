"""
Skrip ekstraksi embedding MobileNetV2 (tanpa lapisan klasifikasi) untuk Kenali Batikmu.

Fungsi skrip:
1. Membuat model TFLite feature extractor (`assets/models/batik_embedder.tflite`)
   dari `assets/models/batik_mobilenetv2.tflite` dengan memotong head klasifikasi
   (`FULLY_CONNECTED` + `SOFTMAX`) sehingga outputnya adalah vektor embedding 1280-dimensi
   (`GlobalAveragePooling2D`), tanpa menghapus atau mengubah model lama.
2. Membaca seluruh gambar referensi di `assets/images/batik/` dan mengekstrak
   embedding L2-normalized dengan preprocessing yang identik dengan Flutter:
   - Normalisasi orientasi EXIF (`ImageOps.exif_transpose` <-> `img.bakeOrientation`)
   - Konversi RGB 3 channel
   - Resize 224x224 interpolasi BILINEAR (`Image.Resampling.BILINEAR` <-> `img.Interpolation.linear`)
   - Skala float32 [0.0, 255.0] (preprocess_input [-1, 1] sudah ada di dalam graf TFLite)
3. Menghitung vektor rata-rata (`mean`) dan komponen utama pertama (`pc0`) dari seluruh
   embedding referensi untuk menghilangkan bias latar belakang seragam (mean-centering + PC0 removal),
   lalu menyimpan embedding terproyeksi ke `assets/models/batik_embeddings.json`.
"""

import glob
import json
import os

os.environ['TF_CPP_MIN_LOG_LEVEL'] = '3'

import flatbuffers
import numpy as np
from PIL import Image, ImageOps
import tensorflow as tf
from tensorflow.lite.python import schema_py_generated as schema

BASE_DIR = os.path.abspath(os.path.join(os.path.dirname(__file__), '..', '..'))
SOURCE_TFLITE = os.path.join(BASE_DIR, 'assets', 'models', 'batik_mobilenetv2.tflite')
EMBEDDER_TFLITE = os.path.join(BASE_DIR, 'assets', 'models', 'batik_embedder.tflite')
LABELS_TXT = os.path.join(BASE_DIR, 'assets', 'models', 'labels.txt')
REF_IMAGES_DIR = os.path.join(BASE_DIR, 'assets', 'images', 'batik')
OUTPUT_JSON = os.path.join(BASE_DIR, 'assets', 'models', 'batik_embeddings.json')

INPUT_SIZE = 224
EMBEDDING_TENSOR_INDEX = 174  # Output GlobalAveragePooling2D (MEAN) [1, 1280]
OPS_KEEP_COUNT = 65           # Op 0..64 (berhenti tepat setelah MEAN, sebelum FC + SOFTMAX)


def build_embedder_tflite() -> None:
    """Membuat batik_embedder.tflite (tanpa classification head) dari model lama."""
    with open(SOURCE_TFLITE, 'rb') as f:
        buf = bytearray(f.read())

    model_obj = schema.ModelT.InitFromPackedBuf(buf, 0)
    sg = model_obj.subgraphs[0]

    # Verifikasi graf model sumber agar tidak salah potong
    assert len(sg.operators) >= OPS_KEEP_COUNT, (
        f'Jumlah op model ({len(sg.operators)}) lebih kecil dari {OPS_KEEP_COUNT}'
    )
    assert list(sg.operators[OPS_KEEP_COUNT - 1].outputs) == [EMBEDDING_TENSOR_INDEX], (
        f'Op {OPS_KEEP_COUNT - 1} tidak menghasilkan tensor {EMBEDDING_TENSOR_INDEX}'
    )

    sg.operators = sg.operators[:OPS_KEEP_COUNT]
    sg.outputs = [EMBEDDING_TENSOR_INDEX]

    builder = flatbuffers.Builder(1024 * 1024)
    model_off = model_obj.Pack(builder)
    builder.Finish(model_off, b'TFL3')
    out_bytes = bytes(builder.Output())

    with open(EMBEDDER_TFLITE, 'wb') as f:
        f.write(out_bytes)
    print(f'[1/3] Saved {EMBEDDER_TFLITE} ({len(out_bytes):,} bytes)')


def preprocess_pil(pil_img: Image.Image) -> np.ndarray:
    """Preprocessing identik dengan Dart `BatikClassifierService._preprocessImage`."""
    im = ImageOps.exif_transpose(pil_img).convert('RGB')
    im = im.resize((INPUT_SIZE, INPUT_SIZE), Image.Resampling.BILINEAR)
    arr = np.asarray(im, dtype=np.float32)
    return np.expand_dims(arr, axis=0)


def l2_normalize(vec: np.ndarray) -> np.ndarray:
    norm = float(np.linalg.norm(vec))
    if norm < 1e-12:
        return vec
    return vec / norm


def resolve_motif_label(filename: str, labels: list[str]) -> str:
    """Mencocokkan nama file referensi (<slug>_cover.webp / <slug>_gal_1.webp) ke labels.txt."""
    if '_cover.' in filename:
        slug = filename.rsplit('_cover.', 1)[0]
    elif '_gal_' in filename:
        slug = filename.rsplit('_gal_', 1)[0]
    else:
        slug = os.path.splitext(filename)[0]

    candidate = f'batik_{slug}'
    if candidate in labels:
        return candidate
    if slug in labels:
        return slug
    raise ValueError(f'File referensi tidak cocok dengan label mana pun: {filename}')


def extract_all() -> None:
    with open(LABELS_TXT, 'r', encoding='utf-8') as f:
        labels = [line.strip() for line in f if line.strip()]

    interp = tf.lite.Interpreter(model_path=EMBEDDER_TFLITE)
    interp.allocate_tensors()
    in_idx = interp.get_input_details()[0]['index']
    out_idx = interp.get_output_details()[0]['index']

    image_paths = sorted(glob.glob(os.path.join(REF_IMAGES_DIR, '*.webp')))
    if not image_paths:
        raise FileNotFoundError(f'Tidak ada gambar referensi di {REF_IMAGES_DIR}')

    records = []
    raw_vecs = []

    for path in image_paths:
        fname = os.path.basename(path)
        label = resolve_motif_label(fname, labels)
        with Image.open(path) as img:
            inp = preprocess_pil(img)
        interp.set_tensor(in_idx, inp)
        interp.invoke()
        emb = interp.get_tensor(out_idx)[0].copy()
        emb_norm = l2_normalize(emb)
        records.append((label, fname, emb_norm))
        raw_vecs.append(emb_norm)

    mat = np.stack(raw_vecs, axis=0)
    mean_vec = np.mean(mat, axis=0)
    centered = mat - mean_vec
    _, _, vt = np.linalg.svd(centered, full_matrices=False)
    pc0_vec = vt[0]

    # Proyeksikan seluruh vektor referensi: (e - mean) lalu buang komponen pc0, lalu L2-normalize
    motifs_map: dict[str, list[dict]] = {lbl: [] for lbl in labels}
    for label, fname, emb_norm in records:
        v = emb_norm - mean_vec
        v = v - float(np.dot(v, pc0_vec)) * pc0_vec
        v = l2_normalize(v)
        motifs_map[label].append({
            'file': fname,
            'embedding': [round(float(x), 6) for x in v.tolist()],
        })

    payload = {
        'version': 1,
        'model': 'batik_embedder.tflite',
        'embedding_dim': int(mat.shape[1]),
        'total_references': len(records),
        'labels': labels,
        'mean': [round(float(x), 6) for x in mean_vec.tolist()],
        'pc0': [round(float(x), 6) for x in pc0_vec.tolist()],
        'motifs': motifs_map,
    }

    with open(OUTPUT_JSON, 'w', encoding='utf-8') as f:
        json.dump(payload, f, separators=(',', ':'))

    counts = {k: len(v) for k, v in motifs_map.items()}
    print(f'[2/3] Extracted {len(records)} embeddings across {len(labels)} motifs.')
    print(f'[3/3] Saved {OUTPUT_JSON} ({os.path.getsize(OUTPUT_JSON):,} bytes)')
    print(f'      Refs per motif: min={min(counts.values())}, max={max(counts.values())}')


if __name__ == '__main__':
    build_embedder_tflite()
    extract_all()
