import 'dart:typed_data';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:batikmu/core/config/scan_thresholds_config.dart';
import 'package:batikmu/core/services/classifier_service.dart';
import 'package:batikmu/core/utils/webp_converter.dart';
import 'package:batikmu/providers/quiz_provider.dart';
import 'package:batikmu/models/app_models.dart';
import 'package:batikmu/widgets/scan_result_sheet.dart';
import '../test_helper.dart';

List<MotifSimilarityMatch> _sampleMatches({
  required List<double> scores,
  List<double>? rawScores,
}) {
  final sampleMotifs = [
    BatikMotifModel(
      id: 7,
      name: 'Batik Mega Mendung',
      slug: 'batik_mega_mendung',
      originRegion: 'Cirebon',
      shortDescription: 'Motif awan berlapis khas Cirebon.',
      mlClassIndex: 6,
    ),
    BatikMotifModel(
      id: 6,
      name: 'Batik Kawung',
      slug: 'batik_kawung',
      originRegion: 'Yogyakarta',
      shortDescription: 'Motif geometris empat bulatan simetris.',
      mlClassIndex: 5,
    ),
    BatikMotifModel(
      id: 9,
      name: 'Batik Parang',
      slug: 'batik_parang',
      originRegion: 'Solo & Yogyakarta',
      shortDescription: 'Motif garis miring menyerupai ombak.',
      mlClassIndex: 8,
    ),
    BatikMotifModel(
      id: 14,
      name: 'Batik Sidomukti',
      slug: 'batik_sidomukti',
      originRegion: 'Surakarta',
      shortDescription: 'Motif klasik harapan kemakmuran.',
      mlClassIndex: 13,
    ),
    BatikMotifModel(
      id: 17,
      name: 'Batik Tuntrum',
      slug: 'batik_tuntrum',
      originRegion: 'Surakarta',
      shortDescription: 'Motif bunga bertabur bintang kecil.',
      mlClassIndex: 16,
    ),
  ];

  return List.generate(scores.length, (i) {
    final m = sampleMotifs[i % sampleMotifs.length];
    return MotifSimilarityMatch(
      motif: m,
      score: scores[i],
      rawScore: rawScores != null ? rawScores[i] : scores[i] * 0.5,
    );
  });
}

void main() {
  setupTestEnvironment();

  group('ScanThresholdsConfig - Pemetaan Linear & 3 Kategori', () {
    test('Pemetaan linear bersifat monoton naik dan tetap dalam [0.0, 1.0]', () {
      double prev = -1.0;
      for (double raw = 0.0; raw <= 0.80; raw += 0.005) {
        final mapped = ScanThresholdsConfig.mapRawScoreToLinearScore(raw);
        expect(mapped, inInclusiveRange(0.0, 1.0));
        expect(mapped, greaterThanOrEqualTo(prev));
        prev = mapped;
      }
    });

    test('Ketepatan kategori di 3 rentang (<30%, 30%-50%, >50%)', () {
      // < 30%: raw < 0.225
      final rawNotBatik = [0.00, 0.10, 0.199, 0.224];
      for (final raw in rawNotBatik) {
        final mapped = ScanThresholdsConfig.mapRawScoreToLinearScore(raw);
        expect((mapped * 100).round(), lessThan(30));
        expect(
          ScanThresholdsConfig.categorizeFromMappedScore(mapped),
          ScanResultCategory.notBatik,
        );
        expect(
          ScanThresholdsConfig.categorizeFromRawScore(raw),
          ScanResultCategory.notBatik,
        );
      }

      // 30% - 50%: 0.225 <= raw <= 0.290
      final rawUncertain = [0.225, 0.250, 0.290];
      for (final raw in rawUncertain) {
        final mapped = ScanThresholdsConfig.mapRawScoreToLinearScore(raw);
        final pct = (mapped * 100).round();
        expect(pct, inInclusiveRange(30, 50));
        expect(
          ScanThresholdsConfig.categorizeFromMappedScore(mapped),
          ScanResultCategory.uncertain,
        );
      }

      // > 50%: raw > 0.290
      final rawCertain = [0.291, 0.350, 0.550, 0.700];
      for (final raw in rawCertain) {
        final mapped = ScanThresholdsConfig.mapRawScoreToLinearScore(raw);
        final pct = (mapped * 100).round();
        expect(pct, greaterThan(50));
        expect(pct, lessThanOrEqualTo(100));
        expect(
          ScanThresholdsConfig.categorizeFromMappedScore(mapped),
          ScanResultCategory.batikInDataset,
        );
      }
    });

    test('Konsistensi ranking: peringkat 2..5 tidak pernah melebihi peringkat 1', () {
      final rawTop5 = [0.420, 0.310, 0.280, 0.210, 0.140];
      final mappedTop5 = rawTop5
          .map(ScanThresholdsConfig.mapRawScoreToLinearScore)
          .toList();
      for (int i = 1; i < mappedTop5.length; i++) {
        expect(mappedTop5[i], lessThanOrEqualTo(mappedTop5[0]));
        expect(mappedTop5[i], lessThanOrEqualTo(mappedTop5[i - 1]));
      }
    });
  });

  group('ScanResultSheetContent - Aturan UI 3 Kategori & Scan Praktikum', () {
    testWidgets('Kategori < 30% (Bukan Batik): sembunyikan peringkat 5 & kartu motif', (
      tester,
    ) async {
      bool scanAgainTapped = false;
      final matches = _sampleMatches(scores: [0.25, 0.21, 0.18, 0.15, 0.11]);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ScanResultSheetContent(
              matches: matches,
              category: ScanResultCategory.notBatik,
              photoPreview: const SizedBox(width: 48, height: 48),
              onScanAgain: () => scanAgainTapped = true,
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Bukan Batik'), findsOneWidget);
      expect(find.text('25%'), findsOneWidget);
      expect(find.text('kemiripan'), findsOneWidget);
      expect(find.text(ScanThresholdsConfig.messageNotBatik), findsOneWidget);
      expect(find.text('Scan Lagi'), findsOneWidget);

      // Wajib dihapus saat Bukan Batik (< 30%)
      expect(find.text('Top 5 Kemiripan Motif'), findsNothing);
      expect(find.text('Peringkat 5 Motif Terdekat'), findsNothing);
      expect(find.text('PALING COCOK'), findsNothing);
      expect(find.text('Batik Mega Mendung'), findsNothing);
      expect(find.text('Cirebon'), findsNothing);
      expect(find.text('Motif awan berlapis khas Cirebon.'), findsNothing);

      await tester.tap(find.text('Scan Lagi'));
      await tester.pump();
      expect(scanAgainTapped, isTrue);
    });

    testWidgets('Kategori 30%-50% (Belum Yakin): tampilkan PALING MIRIP & peringkat 5', (
      tester,
    ) async {
      final matches = _sampleMatches(scores: [0.42, 0.36, 0.29, 0.22, 0.16]);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ScanResultSheetContent(
              matches: matches,
              category: ScanResultCategory.uncertain,
              photoPreview: const SizedBox(width: 48, height: 48),
              onScanAgain: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Kami Belum Yakin'), findsOneWidget);
      expect(find.text('PALING MIRIP'), findsOneWidget);
      expect(find.text('PALING COCOK'), findsNothing);
      expect(find.text('Peringkat 5 Motif Terdekat'), findsOneWidget);
      expect(find.text(ScanThresholdsConfig.messageUncertain), findsOneWidget);
      expect(find.text('42%'), findsWidgets);
    });

    testWidgets('Kategori > 50% (Batik Dataset): tampilkan Top 5 & PALING COCOK', (
      tester,
    ) async {
      final matches = _sampleMatches(scores: [0.88, 0.54, 0.41, 0.27, 0.19]);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ScanResultSheetContent(
              matches: matches,
              category: ScanResultCategory.batikInDataset,
              photoPreview: const SizedBox(width: 48, height: 48),
              onScanAgain: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text('Top 5 Kemiripan Motif'), findsOneWidget);
      expect(find.text('PALING COCOK'), findsOneWidget);
      expect(find.text('Peringkat 5 Motif Terdekat'), findsOneWidget);
      expect(find.text('88%'), findsWidgets);
      expect(find.text('Batik Mega Mendung'), findsWidgets);
      expect(find.text('Cirebon'), findsWidgets);
    });

    testWidgets('Scan Praktikum target tidak cocok menampilkan pesan khusus & belum lulus', (
      tester,
    ) async {
      final matches = _sampleMatches(scores: [0.82, 0.50, 0.38, 0.25, 0.14]);

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: ScanResultSheetContent(
              matches: matches,
              category: ScanResultCategory.batikInDataset,
              photoPreview: const SizedBox(width: 48, height: 48),
              isPracticeMode: true,
              targetModuleTitle: 'Batik Kawung',
              isTargetMatched: false,
              isPracticePassed: false,
              practiceFeedback: ScanThresholdsConfig.messagePracticeWrongTarget,
              onScanAgain: () {},
            ),
          ),
        ),
      );
      await tester.pumpAndSettle();

      expect(find.text(ScanThresholdsConfig.messagePracticeWrongTarget), findsOneWidget);
      expect(find.text('Top 5 Kemiripan Motif'), findsOneWidget);
      expect(find.text('Peringkat 5 Motif Terdekat'), findsOneWidget);
    });
  });

  group('Ekstraksi Skor Target Modul dari Top-5', () {
    final top5Sample = [
      BatikClassificationResult(
        classIndex: 6,
        label: 'batik_mega_mendung',
        motifName: 'Batik Mega Mendung',
        confidence: 0.95,
        rawScore: 0.52,
        motifId: 7,
      ),
      BatikClassificationResult(
        classIndex: 0,
        label: 'batik_betawi',
        motifName: 'Batik Betawi',
        confidence: 0.24,
        rawScore: 0.20,
        motifId: 1,
      ),
    ];

    test('Mengambil skor milik motif target dari Top-5 jika ada (bukan skor #1 motif lain)', () {
      final score = BatikClassifierService.resolveTargetConfidenceInMatches(
        top5Sample,
        category: ScanResultCategory.batikInDataset,
        targetMotifId: 1,
        targetMotifSlug: 'batik_betawi',
        targetModuleTitle: 'Batik Betawi',
      );
      expect(score, closeTo(0.24, 1e-6));
    });

    test('Mengembalikan 0.0 jika motif target tidak masuk Top-5', () {
      final score = BatikClassifierService.resolveTargetConfidenceInMatches(
        top5Sample,
        category: ScanResultCategory.batikInDataset,
        targetMotifId: 9,
        targetMotifSlug: 'batik_parang',
        targetModuleTitle: 'Batik Parang',
      );
      expect(score, equals(0.0));
    });

    test('Mengembalikan 0.0 jika hasil berstatus Bukan Batik', () {
      final score = BatikClassifierService.resolveTargetConfidenceInMatches(
        top5Sample,
        category: ScanResultCategory.notBatik,
        targetMotifId: 1,
        targetMotifSlug: 'batik_betawi',
        targetModuleTitle: 'Batik Betawi',
      );
      expect(score, equals(0.0));
    });
  });

  group('WebpConverter', () {
    test('Mendeteksi header biner RIFF....WEBP secara akurat', () {
      final validWebp = Uint8List.fromList([
        0x52, 0x49, 0x46, 0x46, // RIFF
        0x24, 0x00, 0x00, 0x00,
        0x57, 0x45, 0x42, 0x50, // WEBP
        0x56, 0x50, 0x38, 0x20,
      ]);
      final jpegHeader = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 0, 1, 2, 3, 4, 5, 6, 7]);

      expect(WebpConverter.isWebpBytes(validWebp), isTrue);
      expect(WebpConverter.isWebpBytes(jpegHeader), isFalse);
    });

    test('convertToWebp mempertahankan bytes yang sudah berformat WebP tanpa re-encode', () async {
      final validWebp = Uint8List.fromList([
        0x52, 0x49, 0x46, 0x46,
        0x24, 0x00, 0x00, 0x00,
        0x57, 0x45, 0x42, 0x50,
      ]);
      final res = await WebpConverter.convertToWebp(validWebp);
      expect(res.isWebp, isTrue);
      expect(res.extension, equals('webp'));
      expect(res.mimeType, equals('image/webp'));
      expect(res.bytes, equals(validWebp));
    });

    test('convertToWebp fallback aman di test host tanpa plugin native', () async {
      final sample = Uint8List.fromList([0xFF, 0xD8, 0xFF, 0xE0, 1, 2, 3, 4]);
      final res = await WebpConverter.convertToWebp(sample);
      expect(res.bytes, equals(sample));
      expect(res.extension, equals('jpg'));
    });
  });

  group('Best Score Retention Kuis Praktikum', () {
    test('Percobaan pertama selalu disimpan termasuk skor 0', () {
      expect(
        QuizProvider.shouldReplacePracticeResult(
          newScore: 0,
          newPassed: false,
          existingScore: null,
          existingPassed: false,
          hasExistingAttempt: false,
        ),
        isTrue,
      );
    });

    test('Skor lebih kecil atau sama (40 -> 20) tidak menimpa nilai & foto lama', () {
      expect(
        QuizProvider.shouldReplacePracticeResult(
          newScore: 20,
          newPassed: false,
          existingScore: 40,
          existingPassed: false,
          hasExistingAttempt: true,
        ),
        isFalse,
      );
      expect(
        QuizProvider.shouldReplacePracticeResult(
          newScore: 40,
          newPassed: false,
          existingScore: 40,
          existingPassed: false,
          hasExistingAttempt: true,
        ),
        isFalse,
      );
    });

    test('Skor lebih tinggi (40 -> 65 atau 40 -> 85) menimpa nilai & foto lama', () {
      expect(
        QuizProvider.shouldReplacePracticeResult(
          newScore: 65,
          newPassed: false,
          existingScore: 40,
          existingPassed: false,
          hasExistingAttempt: true,
        ),
        isTrue,
      );
      expect(
        QuizProvider.shouldReplacePracticeResult(
          newScore: 85,
          newPassed: true,
          existingScore: 40,
          existingPassed: false,
          hasExistingAttempt: true,
        ),
        isTrue,
      );
    });

    test('Yang sudah lulus (80) tidak tertimpa oleh nilai lebih rendah (75) atau gagal (90)', () {
      expect(
        QuizProvider.shouldReplacePracticeResult(
          newScore: 75,
          newPassed: true,
          existingScore: 80,
          existingPassed: true,
          hasExistingAttempt: true,
        ),
        isFalse,
      );
      expect(
        QuizProvider.shouldReplacePracticeResult(
          newScore: 90,
          newPassed: false,
          existingScore: 80,
          existingPassed: true,
          hasExistingAttempt: true,
        ),
        isFalse,
      );
    });

    test('Nilai lama berstatus Belum Sesuai (80, passed=false) dapat langsung di-replace oleh scan baru (55, passed=false)', () {
      expect(
        QuizProvider.shouldReplacePracticeResult(
          newScore: 55,
          newPassed: false,
          existingScore: 80,
          existingPassed: false,
          hasExistingAttempt: true,
          passingScore: 70,
        ),
        isTrue,
      );
    });
  });
}
