/// Kategori hasil pemindaian motif batik berdasarkan skor kemiripan peringkat #1.
enum ScanResultCategory {
  /// Di bawah 30%: gambar bukan batik
  notBatik,

  /// 30% sampai 50%: ada karakter batik namun tidak cocok dengan koleksi dataset
  uncertain,

  /// Di atas 50%: batik dikenali dalam dataset
  batikInDataset,
}

/// Konfigurasi terpusat ambang batas, parameter cosine similarity, dan pemetaan linear skor.
///
/// Seluruh angka ambang diturunkan dari hasil kalibrasi uji nyata menggunakan
/// model `batik_embedder.tflite` terhadap 120 referensi di `assets/images/batik/`
/// serta sampel non-batik (tekstur bergaris, dinding, kain polos, bunga, wajah,
/// kotak-kotak, tenun) dan simulasi batik di luar dataset.
class ScanThresholdsConfig {
  ScanThresholdsConfig._();

  // ── Parameter Cosine Similarity ───────────────────────────────────────────

  /// Jumlah referensi terdekat per motif yang dirata-ratakan skor cosine-nya.
  /// Dengan 6 gambar referensi per motif, rata-rata 2 referensi terdekat
  /// memberi akurasi Leave-One-Out terbaik (84.2%) sekaligus tahan outlier.
  static const int topKNearestReferences = 2;

  /// Terapkan proyeksi mean-centering + penghapusan komponen utama pertama (PC0)
  /// yang tersimpan di `assets/models/batik_embeddings.json`.
  static const bool applyPc0Removal = true;

  // ── Ambang Skor Mentah (Cosine Similarity Terproyeksi) ────────────────────

  /// Batas bawah skor mentah yang dipetakan ke 0%.
  static const double rawMinScore = 0.050;

  /// Ambang batas atas "Bukan Batik" (< 30%).
  /// Skor mentah < 0.225 dipetakan linear ke 0% - 29%.
  static const double rawNotBatikThreshold = 0.225;

  /// Ambang batas atas "Belum Yakin" (30% - 50%).
  /// Skor mentah 0.225 .. 0.290 dipetakan linear ke 30% - 50%.
  static const double rawUncertainThreshold = 0.290;

  /// Batas atas skor mentah yang dipetakan ke 100%.
  /// Skor mentah > 0.290 dipetakan linear ke 51% - 100%.
  static const double rawCertainMaxScore = 0.550;

  // ── Ambang Persentase Akhir (0.0 - 1.0) ───────────────────────────────────

  static const double pctNotBatikMax = 0.294; // round() <= 29%
  static const double pctUncertainMin = 0.300; // round() >= 30%
  static const double pctUncertainMax = 0.500; // round() <= 50%
  static const double pctCertainMin = 0.510; // round() >= 51%

  // ── Pesan & Label Resmi UI ───────────────────────────────────────────────

  static const String titleNotBatik = 'Bukan Batik';
  static const String titleUncertain = 'Kami Belum Yakin';
  static const String titleBatik = 'Top 5 Kemiripan Motif';

  static const String badgeCertain = 'PALING COCOK';
  static const String badgeUncertain = 'PALING MIRIP';
  static const String similarityUnitLabel = 'kemiripan';

  static const String messageNotBatik =
      'Sepertinya gambar ini belum menunjukkan motif batik. Coba arahkan kamera ke kain batik dengan cahaya yang cukup. Tahukah kamu? Motif batik umumnya tersusun dari ornamen utama, ornamen pengisi, dan isen-isen.';

  static const String messageUncertain =
      'Gambar ini punya kemiripan dengan karakter batik, tetapi belum cocok dengan koleksi kami. Batik Nusantara sangat beragam! Coba foto lebih dekat, atau cari tahu motif ini dari perajin batik.';

  static const String messagePracticeWrongTarget =
      'Motifnya belum sesuai target, coba lagi ya!';

  // ── Pemetaan Linear & Kategorisasi ────────────────────────────────────────

  /// Memetakan skor cosine mentah secara piecewise-linear ke rentang [0.0, 1.0]
  /// yang sejalan tepat dengan tiga kategori hasil (< 30%, 30%-50%, > 50%).
  ///
  /// Sifat: monoton naik secara ketat sehingga urutan peringkat 1..5 tidak pernah
  /// terbalik dan angka peringkat 2..5 tidak pernah melebihi peringkat 1.
  static double mapRawScoreToLinearScore(double rawScore) {
    if (rawScore < rawNotBatikThreshold) {
      final span = rawNotBatikThreshold - rawMinScore;
      final t = span > 0 ? ((rawScore - rawMinScore) / span).clamp(0.0, 1.0) : 0.0;
      return t * pctNotBatikMax;
    }

    if (rawScore <= rawUncertainThreshold) {
      final span = rawUncertainThreshold - rawNotBatikThreshold;
      final t = span > 0
          ? ((rawScore - rawNotBatikThreshold) / span).clamp(0.0, 1.0)
          : 0.0;
      return pctUncertainMin + t * (pctUncertainMax - pctUncertainMin);
    }

    final span = rawCertainMaxScore - rawUncertainThreshold;
    final t = span > 0
        ? ((rawScore - rawUncertainThreshold) / span).clamp(0.0, 1.0)
        : 1.0;
    return pctCertainMin + t * (1.0 - pctCertainMin);
  }

  /// Menentukan kategori hasil dari skor cosine mentah peringkat #1.
  static ScanResultCategory categorizeFromRawScore(double rawScore) {
    if (rawScore < rawNotBatikThreshold) {
      return ScanResultCategory.notBatik;
    }
    if (rawScore <= rawUncertainThreshold) {
      return ScanResultCategory.uncertain;
    }
    return ScanResultCategory.batikInDataset;
  }

  /// Menentukan kategori hasil dari skor persentase akhir (0.0 - 1.0).
  static ScanResultCategory categorizeFromMappedScore(double mappedScore) {
    final pct = (mappedScore * 100).round();
    if (pct < 30) {
      return ScanResultCategory.notBatik;
    }
    if (pct <= 50) {
      return ScanResultCategory.uncertain;
    }
    return ScanResultCategory.batikInDataset;
  }
}
