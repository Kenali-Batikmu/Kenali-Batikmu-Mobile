import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:image/image.dart' as img;
import '../config/scan_thresholds_config.dart';
import 'tflite_runner.dart';

import '../../models/app_models.dart';

/// Hasil inferensi klasifikasi motif batik untuk satu kelas motif.
class BatikClassificationResult {
  final int classIndex;
  final String label;
  final String motifName;

  /// Persentase akhir yang sudah dipetakan secara linear ke rentang [0.0, 1.0].
  final double confidence;

  /// Skor cosine similarity mentah sebelum pemetaan linear.
  final double rawScore;

  final int? motifId;

  BatikClassificationResult({
    required this.classIndex,
    required this.label,
    required this.motifName,
    required this.confidence,
    this.rawScore = 0.0,
    this.motifId,
  });

  @override
  String toString() => '$motifName (${(confidence * 100).toStringAsFixed(1)}%)';
}

/// Hasil analisis terpadu Scan Foto maupun Scan Praktikum.
///
/// Menjamin konsistensi angka: kartu utama menggunakan [top1], kategori
/// ditentukan dari [top1], dan [matches] terurut menurun tanpa nilai
/// peringkat 2..5 yang melebihi peringkat 1.
class BatikScanAnalysis {
  final List<BatikClassificationResult> matches;
  final ScanResultCategory category;

  /// Khusus Scan Praktikum: apakah peringkat #1 sesuai target modul.
  final bool isTargetMatched;

  /// Khusus Scan Praktikum: apakah memenuhi seluruh syarat kelulusan.
  final bool isPracticePassed;

  /// Pesan khusus praktikum (misal saat motif dikenali namun bukan target).
  final String? practiceFeedback;

  /// Khusus Scan Praktikum: skor kecocokan milik motif target dari Top-5 (0.0 jika tidak masuk Top-5 atau Bukan Batik).
  final double? targetConfidence;

  const BatikScanAnalysis({
    required this.matches,
    required this.category,
    this.isTargetMatched = true,
    this.isPracticePassed = false,
    this.practiceFeedback,
    this.targetConfidence,
  });

  BatikClassificationResult? get top1 => matches.isNotEmpty ? matches.first : null;
}

/// Service On-Device AI untuk pengenalan motif batik berbasis embedding MobileNetV2
/// (tanpa lapisan klasifikasi softmax) dan cosine similarity terhadap gambar referensi.
class BatikClassifierService {
  BatikClassifierService._();
  static final BatikClassifierService instance = BatikClassifierService._();

  // Model feature extractor (MobileNetV2 tanpa head klasifikasi)
  static const String _embedderAssetPath = 'assets/models/batik_embedder.tflite';
  // Model klasifikasi lama tetap disimpan di assets dan tidak dihapus
  // ignore: unused_field
  static const String _legacyClassifierAssetPath = 'assets/models/batik_mobilenetv2.tflite';
  static const String _labelsAssetPath = 'assets/models/labels.txt';
  static const String _embeddingsAssetPath = 'assets/models/batik_embeddings.json';
  static const int inputSize = 224;

  TFLiteModelRunner? _runner;
  List<String> _labels = [];
  int _embeddingDim = 1280;
  List<double> _meanEmbedding = [];
  List<double> _pc0Embedding = [];
  final Map<String, List<List<double>>> _referenceEmbeddings = {};
  bool _isInitialized = false;

  bool get isInitialized => _isInitialized;
  bool get hasInterpreter => _runner != null && _referenceEmbeddings.isNotEmpty;

  /// Inisialisasi model embedder TFLite, label, dan bank embedding referensi dari assets.
  Future<void> initialize() async {
    if (_isInitialized) return;

    try {
      // 1. Muat label kelas
      final labelsData = await rootBundle.loadString(_labelsAssetPath);
      _labels = labelsData
          .split('\n')
          .map((s) => s.trim())
          .where((s) => s.isNotEmpty)
          .toList();

      // 2. Muat bank embedding referensi hasil ekstraksi skrip Python
      final embJsonStr = await rootBundle.loadString(_embeddingsAssetPath);
      final Map<String, dynamic> embJson =
          jsonDecode(embJsonStr) as Map<String, dynamic>;

      _embeddingDim = (embJson['embedding_dim'] as num?)?.toInt() ?? 1280;
      _meanEmbedding = ((embJson['mean'] as List<dynamic>?) ?? [])
          .map((e) => (e as num).toDouble())
          .toList();
      _pc0Embedding = ((embJson['pc0'] as List<dynamic>?) ?? [])
          .map((e) => (e as num).toDouble())
          .toList();

      _referenceEmbeddings.clear();
      final motifsJson = embJson['motifs'] as Map<String, dynamic>? ?? {};
      for (final entry in motifsJson.entries) {
        final refs = <List<double>>[];
        final items = entry.value as List<dynamic>;
        for (final item in items) {
          final map = item as Map<String, dynamic>;
          final vec = (map['embedding'] as List<dynamic>)
              .map((v) => (v as num).toDouble())
              .toList();
          if (vec.length == _embeddingDim) {
            refs.add(vec);
          }
        }
        if (refs.isNotEmpty) {
          _referenceEmbeddings[entry.key] = refs;
        }
      }

      debugPrint(
        'TFLite Embedder: Memuat ${_labels.length} label & ${_referenceEmbeddings.length} kelompok referensi',
      );

      // 3. Inisialisasi Runner TFLite embedder (aman untuk multi-platform)
      _runner = await createTFLiteRunner(_embedderAssetPath);

      _isInitialized = true;
    } catch (e) {
      debugPrint('TFLite initialize error: $e');
      _isInitialized = true; // Tandai agar tidak loop error
    }
  }

  /// Format label slug (misal: batik_mega_mendung) menjadi nama tampilan indah.
  String formatMotifName(String label) {
    return label
        .replaceAll('batik_', '')
        .split('_')
        .map((w) => w.isNotEmpty ? '${w[0].toUpperCase()}${w.substring(1)}' : '')
        .join(' ');
  }

  /// Pra-proses gambar yang IDENTIK dengan `tool/ml/extract_embeddings.py`:
  /// 1. Normalisasi orientasi EXIF (`bakeOrientation` <-> `ImageOps.exif_transpose`)
  /// 2. Konversi RGB 3 channel (`numChannels: 3` <-> `.convert('RGB')`)
  /// 3. Resize ke 224x224 dengan interpolasi linear/bilinear
  /// 4. Nilai float [0.0, 255.0] karena layer `preprocess_input` ada di dalam graf TFLite
  List<List<List<List<double>>>> _preprocessImage(img.Image image) {
    final oriented = img.bakeOrientation(image);
    final rgb = oriented.numChannels == 3 ? oriented : oriented.convert(numChannels: 3);
    final resized = img.copyResize(
      rgb,
      width: inputSize,
      height: inputSize,
      interpolation: img.Interpolation.linear,
    );

    return List.generate(
      1,
      (_) => List.generate(
        inputSize,
        (y) => List.generate(
          inputSize,
          (x) {
            final pixel = resized.getPixel(x, y);
            return [
              pixel.r.toDouble(),
              pixel.g.toDouble(),
              pixel.b.toDouble(),
            ];
          },
        ),
      ),
    );
  }

  /// Normalisasi L2 sebuah vektor embedding.
  List<double> _l2Normalize(List<double> vec) {
    double sumSq = 0.0;
    for (final v in vec) {
      sumSq += v * v;
    }
    final norm = math.sqrt(sumSq);
    if (norm < 1e-12) return List<double>.from(vec);
    return vec.map((v) => v / norm).toList();
  }

  /// Dot product dua vektor berdimensi sama.
  double _dot(List<double> a, List<double> b) {
    final len = math.min(a.length, b.length);
    double sum = 0.0;
    for (int i = 0; i < len; i++) {
      sum += a[i] * b[i];
    }
    return sum;
  }

  /// Proyeksikan embedding query identik dengan skrip Python:
  /// L2-normalize -> kurangi mean referensi -> (opsional) hilangkan PC0 -> L2-normalize.
  List<double> _projectQueryEmbedding(List<double> rawEmbedding) {
    final normalized = _l2Normalize(rawEmbedding);
    if (_meanEmbedding.length != normalized.length) {
      return normalized;
    }

    final centered = List<double>.generate(
      normalized.length,
      (i) => normalized[i] - _meanEmbedding[i],
    );

    if (ScanThresholdsConfig.applyPc0Removal &&
        _pc0Embedding.length == centered.length) {
      final proj = _dot(centered, _pc0Embedding);
      for (int i = 0; i < centered.length; i++) {
        centered[i] -= proj * _pc0Embedding[i];
      }
    }

    return _l2Normalize(centered);
  }

  /// Mencocokkan motifId dari daftar motif database lokal.
  int? _resolveMotifId(String label, int classIndex, List<BatikMotifModel>? availableMotifs) {
    if (availableMotifs == null || availableMotifs.isEmpty) return null;
    final cleanLabel = label.toLowerCase();
    for (final m in availableMotifs) {
      final slugLower = m.slug.toLowerCase();
      if (m.mlClassIndex == classIndex ||
          slugLower == cleanLabel ||
          'batik_${slugLower.replaceAll('-', '_')}' == cleanLabel) {
        return m.id;
      }
    }
    return null;
  }

  /// Memeriksa apakah hasil [result] cocok dengan motif target modul praktikum.
  static bool matchesTargetMotif(
    BatikClassificationResult result, {
    required int targetMotifId,
    required String targetMotifSlug,
    String? targetModuleTitle,
  }) {
    if (result.motifId != null && result.motifId == targetMotifId) {
      return true;
    }

    final cleanSlug = targetMotifSlug.trim().toLowerCase().replaceAll('-', '_');
    final rLabel = result.label.toLowerCase();
    final rShort = rLabel.replaceAll('batik_', '');
    final targetShort = cleanSlug.replaceAll('batik_', '');
    final rName = result.motifName.toLowerCase();
    final cleanTitle = (targetModuleTitle ?? '').trim().toLowerCase();

    return rLabel == cleanSlug ||
        rLabel == 'batik_$targetShort' ||
        rShort == targetShort ||
        (cleanTitle.isNotEmpty && cleanTitle.contains(rName)) ||
        (cleanTitle.isNotEmpty && cleanTitle.contains(rShort));
  }

  /// Mengambil skor milik motif target dari daftar Top-5 ([matches]).
  /// Jika kategori Bukan Batik atau motif target tidak ada di Top-5, mengembalikan 0.0.
  static double resolveTargetConfidenceInMatches(
    List<BatikClassificationResult> matches, {
    required ScanResultCategory category,
    required int targetMotifId,
    required String targetMotifSlug,
    String? targetModuleTitle,
  }) {
    if (category == ScanResultCategory.notBatik) return 0.0;
    for (final item in matches) {
      if (matchesTargetMotif(
        item,
        targetMotifId: targetMotifId,
        targetMotifSlug: targetMotifSlug,
        targetModuleTitle: targetModuleTitle,
      )) {
        return item.confidence;
      }
    }
    return 0.0;
  }

  /// Menjalankan ekstraksi embedding + cosine similarity + pemetaan linear pada raw bytes.
  /// Tidak ada fallback angka acak: jika interpreter atau referensi tidak tersedia,
  /// mengembalikan hasil kosong.
  Future<BatikScanAnalysis?> analyzeBytes(
    Uint8List bytes, {
    int k = 5,
    List<BatikMotifModel>? availableMotifs,
  }) async {
    await initialize();

    if (bytes.isEmpty || _runner == null || _referenceEmbeddings.isEmpty) {
      return null;
    }

    try {
      final decoded = img.decodeImage(bytes);
      if (decoded == null) return null;

      final input = _preprocessImage(decoded);
      final output = List.generate(1, (_) => List.filled(_embeddingDim, 0.0));
      _runner!.run(input, output);

      final queryEmbedding = _projectQueryEmbedding(output[0]);

      final results = <BatikClassificationResult>[];
      for (int i = 0; i < _labels.length; i++) {
        final label = _labels[i];
        final refs = _referenceEmbeddings[label];
        if (refs == null || refs.isEmpty) continue;

        final sims = refs.map((r) => _dot(queryEmbedding, r)).toList()
          ..sort((a, b) => b.compareTo(a));

        final kUse = math.min(ScanThresholdsConfig.topKNearestReferences, sims.length);
        double sumTop = 0.0;
        for (int j = 0; j < kUse; j++) {
          sumTop += sims[j];
        }
        final avgRawCosine = sumTop / kUse;
        final mappedScore = ScanThresholdsConfig.mapRawScoreToLinearScore(avgRawCosine);

        results.add(
          BatikClassificationResult(
            classIndex: i,
            label: label,
            motifName: formatMotifName(label),
            confidence: mappedScore,
            rawScore: avgRawCosine,
            motifId: _resolveMotifId(label, i, availableMotifs),
          ),
        );
      }

      if (results.isEmpty) return null;

      // Urutkan menurun berdasarkan skor mentah (identik dengan persentase akhir menurun)
      results.sort((a, b) => b.rawScore.compareTo(a.rawScore));

      final topK = results.take(k).toList();
      final category = ScanThresholdsConfig.categorizeFromMappedScore(topK.first.confidence);

      return BatikScanAnalysis(
        matches: topK,
        category: category,
      );
    } catch (e) {
      debugPrint('TFLite analyzeBytes error: $e');
      return null;
    }
  }

  /// Analisis Universal Scan dari `File` atau `Uint8List`.
  Future<BatikScanAnalysis?> analyzeTopK(
    dynamic imageFileOrBytes, {
    int k = 5,
    List<BatikMotifModel>? availableMotifs,
  }) async {
    if (imageFileOrBytes is Uint8List) {
      return analyzeBytes(imageFileOrBytes, k: k, availableMotifs: availableMotifs);
    }
    if (imageFileOrBytes is File && !kIsWeb) {
      try {
        if (!imageFileOrBytes.existsSync()) return null;
        final bytes = await imageFileOrBytes.readAsBytes();
        return await analyzeBytes(bytes, k: k, availableMotifs: availableMotifs);
      } catch (_) {
        return null;
      }
    }
    return null;
  }

  /// Analisis terpadu untuk Scan Praktikum (Targeted Scan):
  /// Menggunakan metode ranking yang sama persis dengan Scan Foto, lalu memeriksa:
  /// 1. Bukan Batik (< 30%) -> gagal
  /// 2. Belum Yakin (30%-50%) -> gagal
  /// 3. Batik dikenali (> 50%) tetapi peringkat #1 != target -> gagal + pesan target salah
  /// 4. Batik dikenali (> 50%) dan peringkat #1 == target -> cek terhadap KKM modul
  Future<BatikScanAnalysis?> analyzeForModule(
    dynamic imageFileOrBytes, {
    required int targetMotifId,
    required String targetMotifSlug,
    String? targetModuleTitle,
    int passingScore = 70,
    List<BatikMotifModel>? availableMotifs,
  }) async {
    final base = await analyzeTopK(
      imageFileOrBytes,
      k: 5,
      availableMotifs: availableMotifs,
    );
    if (base == null || base.top1 == null) return null;

    final top1 = base.top1!;
    final category = base.category;
    final targetScore = resolveTargetConfidenceInMatches(
      base.matches,
      category: category,
      targetMotifId: targetMotifId,
      targetMotifSlug: targetMotifSlug,
      targetModuleTitle: targetModuleTitle,
    );

    if (category == ScanResultCategory.notBatik ||
        category == ScanResultCategory.uncertain) {
      return BatikScanAnalysis(
        matches: base.matches,
        category: category,
        isTargetMatched: false,
        isPracticePassed: false,
        targetConfidence: targetScore,
      );
    }

    final targetMatched = matchesTargetMotif(
      top1,
      targetMotifId: targetMotifId,
      targetMotifSlug: targetMotifSlug,
      targetModuleTitle: targetModuleTitle,
    );

    if (!targetMatched) {
      return BatikScanAnalysis(
        matches: base.matches,
        category: category,
        isTargetMatched: false,
        isPracticePassed: false,
        practiceFeedback: ScanThresholdsConfig.messagePracticeWrongTarget,
        targetConfidence: targetScore,
      );
    }

    final threshold = passingScore > 0 ? passingScore / 100.0 : 0.70;
    final passed = top1.confidence >= threshold;

    return BatikScanAnalysis(
      matches: base.matches,
      category: category,
      isTargetMatched: true,
      isPracticePassed: passed,
      targetConfidence: targetScore,
    );
  }

  // ── API Kompatibilitas Lama ───────────────────────────────────────────────

  Future<List<BatikClassificationResult>> classifyBytes(
    Uint8List bytes, {
    int k = 5,
    List<BatikMotifModel>? availableMotifs,
  }) async {
    final analysis = await analyzeBytes(bytes, k: k, availableMotifs: availableMotifs);
    return analysis?.matches ?? [];
  }

  Future<List<BatikClassificationResult>> classifyTopK(
    dynamic imageFileOrBytes, {
    int k = 5,
    List<BatikMotifModel>? availableMotifs,
  }) async {
    final analysis = await analyzeTopK(
      imageFileOrBytes,
      k: k,
      availableMotifs: availableMotifs,
    );
    return analysis?.matches ?? [];
  }

  Future<BatikClassificationResult?> classifyForModule(
    dynamic imageFileOrBytes, {
    required int targetMotifId,
    required String targetMotifSlug,
    String? targetModuleTitle,
    List<BatikMotifModel>? availableMotifs,
  }) async {
    final analysis = await analyzeForModule(
      imageFileOrBytes,
      targetMotifId: targetMotifId,
      targetMotifSlug: targetMotifSlug,
      targetModuleTitle: targetModuleTitle,
      availableMotifs: availableMotifs,
    );
    return analysis?.top1;
  }

  /// Rating kecocokan praktikum sesuai konvensi Backend & BVA KKM 70%.
  static String getRatingLabel(double score) {
    final normalized = score > 1.0 ? score / 100.0 : score;
    if (normalized >= 0.70) return 'sangat_mirip';
    if (normalized >= 0.50) return 'cukup_mirip';
    return 'perlu_dilatih';
  }

  /// Rating display teks untuk UI.
  static String getRatingDisplay(double score) {
    final normalized = score > 1.0 ? score / 100.0 : score;
    if (normalized >= 0.70) return 'Sangat Mirip';
    if (normalized >= 0.50) return 'Cukup Mirip';
    return 'Perlu Dilatih';
  }

  /// Bersihkan interpreter saat service tidak lagi digunakan.
  void dispose() {
    _runner?.close();
    _runner = null;
    _referenceEmbeddings.clear();
    _meanEmbedding = [];
    _pc0Embedding = [];
    _isInitialized = false;
  }
}
