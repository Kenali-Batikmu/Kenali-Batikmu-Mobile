import 'dart:math' as math;
import 'package:flutter/material.dart';
import '../core/config/scan_thresholds_config.dart';
import '../core/services/classifier_service.dart';
import '../core/theme/app_theme.dart';
import '../models/app_models.dart';

/// Item pasangan motif dan skor kemiripan untuk tampilan peringkat hasil scan.
class MotifSimilarityMatch {
  final BatikMotifModel motif;
  final double score;
  final double rawScore;

  MotifSimilarityMatch({
    required this.motif,
    required this.score,
    this.rawScore = 0.0,
  });
}

/// Mengubah daftar [BatikClassificationResult] menjadi [MotifSimilarityMatch]
/// yang dipasangkan dengan metadata motif dari database lokal.
List<MotifSimilarityMatch> buildMotifMatches(
  List<BatikClassificationResult> results,
  List<BatikMotifModel> availableMotifs,
) {
  final matches = <MotifSimilarityMatch>[];
  for (final res in results) {
    final matchedMotif = availableMotifs.firstWhere(
      (m) =>
          (res.motifId != null && m.id == res.motifId) ||
          m.mlClassIndex == res.classIndex ||
          m.slug.toLowerCase() == res.label.toLowerCase() ||
          m.slug.toLowerCase() ==
              res.label.replaceAll('batik_', '').toLowerCase(),
      orElse: () => BatikMotifModel(
        id: res.motifId ?? (res.classIndex + 1),
        name: res.motifName,
        slug: res.label,
        originRegion: 'Nusantara',
        shortDescription: 'Motif batik nusantara.',
        mlClassIndex: res.classIndex,
      ),
    );
    matches.add(
      MotifSimilarityMatch(
        motif: matchedMotif,
        score: res.confidence,
        rawScore: res.rawScore,
      ),
    );
  }
  return matches;
}

/// Menampilkan Bottom Sheet hasil scan terpadu (dipakai bersama oleh Scan Foto
/// dan Scan Praktikum agar tampilan dan aturannya 100% konsisten).
Future<void> showScanResultBottomSheet({
  required BuildContext context,
  required List<MotifSimilarityMatch> matches,
  required ScanResultCategory category,
  required Widget photoPreview,
  required VoidCallback onScanAgain,
  VoidCallback? onOpenModule,
  bool isPracticeMode = false,
  String? targetModuleTitle,
  bool isTargetMatched = true,
  bool isPracticePassed = false,
  String? practiceFeedback,
  VoidCallback? onBackToHome,
}) {
  return showModalBottomSheet<void>(
    context: context,
    isScrollControlled: true,
    backgroundColor: Colors.transparent,
    builder: (ctx) {
      final screenHeight = MediaQuery.of(ctx).size.height;
      // Untuk Bukan Batik (< 30%), sheet menyesuaikan tinggi konten agar tidak ada ruang kosong
      if (category == ScanResultCategory.notBatik) {
        return ConstrainedBox(
          constraints: BoxConstraints(maxHeight: screenHeight * 0.90),
          child: ScanResultSheetContent(
            matches: matches,
            category: category,
            photoPreview: photoPreview,
            isPracticeMode: isPracticeMode,
            targetModuleTitle: targetModuleTitle,
            isTargetMatched: isTargetMatched,
            isPracticePassed: isPracticePassed,
            practiceFeedback: practiceFeedback,
            onScanAgain: () {
              Navigator.pop(ctx);
              onScanAgain();
            },
            onOpenModule: onOpenModule != null
                ? () {
                    Navigator.pop(ctx);
                    onOpenModule();
                  }
                : null,
            onBackToHome: onBackToHome != null
                ? () {
                    Navigator.pop(ctx);
                    onBackToHome();
                  }
                : null,
          ),
        );
      }

      return DraggableScrollableSheet(
        expand: false,
        initialChildSize: 0.88,
        maxChildSize: 0.95,
        minChildSize: 0.50,
        builder: (context, scrollController) {
          return ScanResultSheetContent(
            scrollController: scrollController,
            matches: matches,
            category: category,
            photoPreview: photoPreview,
            isPracticeMode: isPracticeMode,
            targetModuleTitle: targetModuleTitle,
            isTargetMatched: isTargetMatched,
            isPracticePassed: isPracticePassed,
            practiceFeedback: practiceFeedback,
            onScanAgain: () {
              Navigator.pop(ctx);
              onScanAgain();
            },
            onOpenModule: onOpenModule != null
                ? () {
                    Navigator.pop(ctx);
                    onOpenModule();
                  }
                : null,
            onBackToHome: onBackToHome != null
                ? () {
                    Navigator.pop(ctx);
                    onBackToHome();
                  }
                : null,
          );
        },
      );
    },
  );
}

/// Konten utama Bottom Sheet hasil scan (juga dapat di-render langsung untuk riwayat).
class ScanResultSheetContent extends StatelessWidget {
  final ScrollController? scrollController;
  final List<MotifSimilarityMatch> matches;
  final ScanResultCategory category;
  final Widget photoPreview;
  final VoidCallback onScanAgain;
  final VoidCallback? onOpenModule;
  final VoidCallback? onBackToHome;
  final bool isPracticeMode;
  final String? targetModuleTitle;
  final bool isTargetMatched;
  final bool isPracticePassed;
  final String? practiceFeedback;

  const ScanResultSheetContent({
    super.key,
    this.scrollController,
    required this.matches,
    required this.category,
    required this.photoPreview,
    required this.onScanAgain,
    this.onOpenModule,
    this.onBackToHome,
    this.isPracticeMode = false,
    this.targetModuleTitle,
    this.isTargetMatched = true,
    this.isPracticePassed = false,
    this.practiceFeedback,
  });

  static const Color _brownDark = Color(0xFF3B2314);
  static const Color _brown = Color(0xFF5A3416);
  static const Color _brickRed = Color(0xFFB83B2B);
  static const Color _brickRedSoft = Color(0xFFD9534F);
  static const Color _goldenYellow = Color(0xFFE5A93B);
  static const Color _successGreen = Color(0xFF2E7D32);

  Color _accentColor() {
    switch (category) {
      case ScanResultCategory.notBatik:
        return _brickRed;
      case ScanResultCategory.uncertain:
        return _goldenYellow;
      case ScanResultCategory.batikInDataset:
        return AppTheme.accentGold;
    }
  }

  String _headerTitle() {
    switch (category) {
      case ScanResultCategory.notBatik:
        return ScanThresholdsConfig.titleNotBatik;
      case ScanResultCategory.uncertain:
        return ScanThresholdsConfig.titleUncertain;
      case ScanResultCategory.batikInDataset:
        return ScanThresholdsConfig.titleBatik;
    }
  }

  String _headerSubtitle() {
    switch (category) {
      case ScanResultCategory.notBatik:
        return 'Objek pada foto tidak dikenali sebagai motif batik';
      case ScanResultCategory.uncertain:
        return 'Terdeteksi karakter batik, namun belum pasti cocok';
      case ScanResultCategory.batikInDataset:
        return isPracticeMode
            ? 'Evaluasi kecocokan terhadap target $targetModuleTitle'
            : 'Berdasarkan fitur visual & ornamen kain';
    }
  }

  Color _rankColor(int rank) {
    switch (rank) {
      case 1:
        return _accentColor();
      case 2:
        return const Color(0xFFA8A8A8);
      case 3:
        return const Color(0xFFB0793F);
      default:
        return _brown;
    }
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final sheetBg = isDark ? AppTheme.darkSurface : const Color(0xFFFBF6EC);
    final accent = _accentColor();
    final top1 = matches.isNotEmpty ? matches.first : null;
    final top1Pct = top1 != null ? (top1.score * 100).round().clamp(0, 100) : 0;

    return ClipRRect(
      borderRadius: const BorderRadius.vertical(top: Radius.circular(28)),
      child: Container(
        color: sheetBg,
        child: Stack(
          children: [
            // Pola kawung tipis di seluruh background
            Positioned.fill(
              child: CustomPaint(
                painter: _SheetKawungPainter(
                  color: (isDark ? Colors.white : _brown).withValues(alpha: 0.05),
                  cell: 56,
                ),
              ),
            ),
            SingleChildScrollView(
              controller: scrollController,
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  // ================= HEADER BERPOLA BATIK =================
                  SizedBox(
                    width: double.infinity,
                    child: CustomPaint(
                      painter: _SheetHeaderPainter(
                        top: _brownDark,
                        mid: _brown,
                        bottom: sheetBg,
                        pattern: accent.withValues(alpha: 0.22),
                        fadeHeight: 28,
                      ),
                      child: Padding(
                        padding: const EdgeInsets.fromLTRB(20, 10, 20, 18 + 28),
                        child: Column(
                          children: [
                            Container(
                              width: 42,
                              height: 5,
                              decoration: BoxDecoration(
                                color: Colors.white38,
                                borderRadius: BorderRadius.circular(3),
                              ),
                            ),
                            const SizedBox(height: 16),
                            Row(
                              children: [
                                Container(
                                  width: 60,
                                  height: 60,
                                  decoration: BoxDecoration(
                                    color: Colors.black26,
                                    borderRadius: BorderRadius.circular(16),
                                    border: Border.all(color: accent, width: 2),
                                  ),
                                  clipBehavior: Clip.antiAlias,
                                  child: photoPreview,
                                ),
                                const SizedBox(width: 14),
                                Expanded(
                                  child: Column(
                                    crossAxisAlignment: CrossAxisAlignment.start,
                                    children: [
                                      Row(
                                        children: [
                                          Icon(
                                            category == ScanResultCategory.notBatik
                                                ? Icons.cancel_outlined
                                                : (category == ScanResultCategory.uncertain
                                                    ? Icons.help_outline_rounded
                                                    : Icons.auto_awesome),
                                            size: 13,
                                            color: category == ScanResultCategory.notBatik
                                                ? _brickRedSoft
                                                : accent,
                                          ),
                                          const SizedBox(width: 5),
                                          Text(
                                            isPracticeMode
                                                ? 'HASIL KUIS PRAKTIKUM'
                                                : 'HASIL ANALISIS KAMI',
                                            style: AppTheme.satoshi(
                                              fontSize: 10,
                                              fontWeight: FontWeight.w800,
                                              color: category == ScanResultCategory.notBatik
                                                  ? _brickRedSoft
                                                  : accent,
                                              letterSpacing: 1.2,
                                            ),
                                          ),
                                        ],
                                      ),
                                      const SizedBox(height: 3),
                                      Text(
                                        _headerTitle(),
                                        style: AppTheme.notoSerif(
                                          fontSize: 20,
                                          fontWeight: FontWeight.bold,
                                          color: Colors.white,
                                        ),
                                      ),
                                      const SizedBox(height: 2),
                                      Text(
                                        _headerSubtitle(),
                                        style: AppTheme.inter(
                                          fontSize: 11,
                                          color: Colors.white70,
                                        ),
                                      ),
                                    ],
                                  ),
                                ),
                              ],
                            ),
                            const SizedBox(height: 18),

                            // ============ KARTU UTAMA ============
                            if (category == ScanResultCategory.notBatik)
                              _buildNotBatikMainCard(isDark, top1Pct, top1?.score ?? 0.0)
                            else if (top1 != null)
                              _buildMotifMainCard(
                                isDark: isDark,
                                top1: top1,
                                top1Pct: top1Pct,
                                accent: accent,
                              ),
                          ],
                        ),
                      ),
                    ),
                  ),

                  // ================= KONTEN BAWAH =================
                  Padding(
                    padding: const EdgeInsets.fromLTRB(20, 4, 20, 20),
                    child: Column(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        // Banner pesan khusus Belum Yakin (30%-50%)
                        if (category == ScanResultCategory.uncertain) ...[
                          _buildMessageBanner(
                            isDark: isDark,
                            accent: _goldenYellow,
                            icon: Icons.lightbulb_outline_rounded,
                            message: ScanThresholdsConfig.messageUncertain,
                          ),
                          const SizedBox(height: 16),
                        ],

                        // Banner status khusus Scan Praktikum (untuk kategori Bukan Batik / Belum Yakin / >50%)
                        if (isPracticeMode) ...[
                          _buildPracticeStatusBanner(isDark, top1Pct),
                          const SizedBox(height: 16),
                        ],

                        // Daftar Peringkat 5 Motif Terdekat (DIHAPUS total saat Bukan Batik)
                        if (category != ScanResultCategory.notBatik && matches.isNotEmpty) ...[
                          Row(
                            children: [
                              Container(
                                width: 4,
                                height: 18,
                                decoration: BoxDecoration(
                                  color: accent,
                                  borderRadius: BorderRadius.circular(2),
                                ),
                              ),
                              const SizedBox(width: 8),
                              Text(
                                'Peringkat 5 Motif Terdekat',
                                style: AppTheme.notoSerif(
                                  fontSize: 16,
                                  fontWeight: FontWeight.bold,
                                  color: isDark ? Colors.white : _brownDark,
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: 12),
                          ...List.generate(matches.length, (idx) {
                            final item = matches[idx];
                            final rank = idx + 1;
                            final color = _rankColor(rank);
                            final pct = (item.score * 100).round().clamp(0, 100);
                            return _buildRankItemCard(
                              isDark: isDark,
                              item: item,
                              rank: rank,
                              color: color,
                              pct: pct,
                              accent: accent,
                            );
                          }),
                          const SizedBox(height: 10),
                        ],

                        // ================= TOMBOL AKSI =================
                        _buildActionButtons(context, isDark, top1),
                      ],
                    ),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }

  /// Kartu utama untuk kategori < 30% (Bukan Batik):
  /// TANPA nama motif, asal daerah, deskripsi, atau badge Paling Cocok.
  /// Hanya menampilkan foto, persentase kemiripan, dan pesan edukasi.
  Widget _buildNotBatikMainCard(bool isDark, int pct, double score) {
    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? AppTheme.darkCard : const Color(0xFFFFFBF2),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: _brickRed, width: 1.8),
        boxShadow: [
          BoxShadow(
            color: _brickRed.withValues(alpha: 0.22),
            blurRadius: 18,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              // Foto lebih jelas agar user melihat gambar yang dianalisis
              Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(
                  color: Colors.black12,
                  borderRadius: BorderRadius.circular(16),
                  border: Border.all(color: _brickRed.withValues(alpha: 0.7), width: 1.5),
                ),
                clipBehavior: Clip.antiAlias,
                child: photoPreview,
              ),
              const SizedBox(width: 14),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Container(
                      padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                      decoration: BoxDecoration(
                        color: _brickRed,
                        borderRadius: BorderRadius.circular(20),
                      ),
                      child: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          const Icon(Icons.info_outline, size: 12, color: Colors.white),
                          const SizedBox(width: 4),
                          Text(
                            'BUKAN BATIK',
                            style: AppTheme.satoshi(
                              fontSize: 9.5,
                              fontWeight: FontWeight.w800,
                              color: Colors.white,
                              letterSpacing: 0.6,
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 8),
                    Text(
                      'Kemiripan terlalu rendah ($pct%)',
                      style: AppTheme.notoSerif(
                        fontSize: 15.5,
                        fontWeight: FontWeight.bold,
                        color: isDark ? Colors.white : _brownDark,
                      ),
                    ),
                  ],
                ),
              ),
              const SizedBox(width: 10),
              _buildPercentRing(
                pct: pct,
                score: score,
                ringColor: _brickRed,
                isDark: isDark,
              ),
            ],
          ),
          const SizedBox(height: 14),
          Container(
            padding: const EdgeInsets.all(12),
            decoration: BoxDecoration(
              color: _brickRed.withValues(alpha: isDark ? 0.16 : 0.08),
              borderRadius: BorderRadius.circular(14),
              border: Border.all(color: _brickRed.withValues(alpha: 0.3)),
            ),
            child: Text(
              ScanThresholdsConfig.messageNotBatik,
              style: AppTheme.inter(
                fontSize: 12,
                height: 1.45,
                color: isDark ? Colors.white.withValues(alpha: 0.9) : _brownDark,
              ),
            ),
          ),
        ],
      ),
    );
  }

  /// Kartu utama untuk kategori 30%-50% (Belum Yakin / Paling Mirip)
  /// dan > 50% (Batik dalam Dataset / Paling Cocok).
  Widget _buildMotifMainCard({
    required bool isDark,
    required MotifSimilarityMatch top1,
    required int top1Pct,
    required Color accent,
  }) {
    final bool isUncertain = category == ScanResultCategory.uncertain;
    final badgeLabel = isUncertain
        ? ScanThresholdsConfig.badgeUncertain
        : ScanThresholdsConfig.badgeCertain;

    return Container(
      padding: const EdgeInsets.all(16),
      decoration: BoxDecoration(
        color: isDark ? AppTheme.darkCard : const Color(0xFFFFFBF2),
        borderRadius: BorderRadius.circular(22),
        border: Border.all(color: accent, width: 1.8),
        boxShadow: [
          BoxShadow(
            color: _brown.withValues(alpha: 0.22),
            blurRadius: 20,
            offset: const Offset(0, 8),
          ),
        ],
      ),
      child: Row(
        children: [
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: accent,
                    borderRadius: BorderRadius.circular(20),
                  ),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Icon(
                        isUncertain ? Icons.search_rounded : Icons.emoji_events,
                        size: 12,
                        color: Colors.white,
                      ),
                      const SizedBox(width: 4),
                      Text(
                        badgeLabel,
                        style: AppTheme.satoshi(
                          fontSize: 9.5,
                          fontWeight: FontWeight.w800,
                          color: Colors.white,
                          letterSpacing: 0.6,
                        ),
                      ),
                    ],
                  ),
                ),
                const SizedBox(height: 10),
                Text(
                  top1.motif.name,
                  style: AppTheme.notoSerif(
                    fontSize: 21,
                    fontWeight: FontWeight.bold,
                    color: isDark ? Colors.white : _brownDark,
                  ),
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    const Icon(Icons.location_on, size: 12, color: AppTheme.primary),
                    const SizedBox(width: 3),
                    Flexible(
                      child: Text(
                        top1.motif.originRegion,
                        style: AppTheme.inter(
                          fontSize: 11.5,
                          color: AppTheme.primary,
                          fontWeight: FontWeight.w600,
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                Text(
                  top1.motif.shortDescription,
                  maxLines: 3,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.inter(
                    fontSize: 12,
                    height: 1.4,
                    color: isDark ? Colors.white70 : AppTheme.textSecondary,
                  ),
                ),
              ],
            ),
          ),
          const SizedBox(width: 14),
          _buildPercentRing(
            pct: top1Pct,
            score: top1.score,
            ringColor: accent,
            isDark: isDark,
          ),
        ],
      ),
    );
  }

  Widget _buildPercentRing({
    required int pct,
    required double score,
    required Color ringColor,
    required bool isDark,
  }) {
    return SizedBox(
      width: 78,
      height: 78,
      child: Stack(
        alignment: Alignment.center,
        children: [
          SizedBox(
            width: 78,
            height: 78,
            child: CircularProgressIndicator(
              value: score.clamp(0.0, 1.0),
              strokeWidth: 7,
              strokeCap: StrokeCap.round,
              backgroundColor: ringColor.withValues(alpha: 0.2),
              valueColor: AlwaysStoppedAnimation<Color>(ringColor),
            ),
          ),
          Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Text(
                '$pct%',
                style: AppTheme.satoshi(
                  fontSize: 18,
                  fontWeight: FontWeight.w800,
                  color: isDark ? Colors.white : _brown,
                ),
              ),
              Text(
                ScanThresholdsConfig.similarityUnitLabel,
                style: AppTheme.inter(
                  fontSize: 9.0,
                  color: isDark ? Colors.white60 : AppTheme.textMuted,
                ),
              ),
            ],
          ),
        ],
      ),
    );
  }

  Widget _buildMessageBanner({
    required bool isDark,
    required Color accent,
    required IconData icon,
    required String message,
  }) {
    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: isDark ? 0.16 : 0.12),
        borderRadius: BorderRadius.circular(16),
        border: Border.all(color: accent.withValues(alpha: 0.55), width: 1.2),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Icon(icon, size: 20, color: accent),
          const SizedBox(width: 10),
          Expanded(
            child: Text(
              message,
              style: AppTheme.inter(
                fontSize: 12,
                height: 1.45,
                color: isDark ? Colors.white.withValues(alpha: 0.9) : _brownDark,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPracticeStatusBanner(bool isDark, int top1Pct) {
    final bool isPassed =
        category == ScanResultCategory.batikInDataset &&
        isTargetMatched &&
        isPracticePassed;

    final Color accent;
    final IconData icon;
    final String title;
    final String message;

    if (category == ScanResultCategory.notBatik ||
        category == ScanResultCategory.uncertain) {
      accent = category == ScanResultCategory.notBatik
          ? _brickRed
          : _goldenYellow;
      icon = Icons.menu_book_rounded;
      title = 'Tetap Semangat! Coba Lagi';
      message =
          'Status Praktikum: Belum Lulus ($top1Pct%). Gambar harus dikenali sebagai motif target dengan skor di atas KKM.';
    } else if (!isTargetMatched) {
      accent = _brickRed;
      icon = Icons.warning_amber_rounded;
      title = 'Motif Belum Sesuai Target';
      message =
          practiceFeedback ?? ScanThresholdsConfig.messagePracticeWrongTarget;
    } else if (isPassed) {
      accent = _successGreen;
      icon = Icons.emoji_events_rounded;
      title = 'Selamat! Praktikum Lulus';
      message =
          'Motif sesuai target ${targetModuleTitle ?? ""} dan lulus praktikum ($top1Pct%).';
    } else {
      accent = _goldenYellow;
      icon = Icons.replay_rounded;
      title = 'Sedikit Lagi! Belajar Lagi';
      message =
          'Motif sesuai target ${targetModuleTitle ?? ""}, namun skor $top1Pct% belum melampaui batas kelulusan. Coba foto dengan pencahayaan lebih jelas!';
    }

    return Container(
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: accent.withValues(alpha: isDark ? 0.18 : 0.11),
        borderRadius: BorderRadius.circular(18),
        border: Border.all(color: accent.withValues(alpha: 0.55), width: 1.3),
      ),
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: accent.withValues(alpha: 0.18),
              shape: BoxShape.circle,
            ),
            child: Icon(icon, size: 20, color: accent),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  title,
                  style: AppTheme.satoshi(
                    fontSize: 14,
                    fontWeight: FontWeight.bold,
                    color: isDark ? Colors.white : _brownDark,
                  ),
                ),
                const SizedBox(height: 3),
                Text(
                  message,
                  style: AppTheme.inter(
                    fontSize: 12,
                    height: 1.45,
                    color: isDark
                        ? Colors.white.withValues(alpha: 0.9)
                        : _brownDark,
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildRankItemCard({
    required bool isDark,
    required MotifSimilarityMatch item,
    required int rank,
    required Color color,
    required int pct,
    required Color accent,
  }) {
    return Container(
      margin: const EdgeInsets.only(bottom: 10),
      decoration: BoxDecoration(
        color: isDark ? AppTheme.darkCard : Colors.white,
        borderRadius: BorderRadius.circular(18),
        border: Border.all(
          color: rank == 1
              ? accent.withValues(alpha: 0.8)
              : (isDark ? AppTheme.darkBorder : const Color(0xFFEADFCB)),
        ),
        boxShadow: [
          BoxShadow(
            color: _brown.withValues(alpha: 0.06),
            blurRadius: 8,
            offset: const Offset(0, 3),
          ),
        ],
      ),
      child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(
          children: [
            Row(
              children: [
                Container(
                  width: 36,
                  height: 36,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    gradient: LinearGradient(
                      begin: Alignment.topLeft,
                      end: Alignment.bottomRight,
                      colors: [color.withValues(alpha: 0.85), color],
                    ),
                    boxShadow: [
                      BoxShadow(
                        color: color.withValues(alpha: 0.35),
                        blurRadius: 6,
                        offset: const Offset(0, 2),
                      ),
                    ],
                  ),
                  child: Center(
                    child: Text(
                      '$rank',
                      style: AppTheme.satoshi(
                        fontSize: 15,
                        fontWeight: FontWeight.w800,
                        color: Colors.white,
                      ),
                    ),
                  ),
                ),
                const SizedBox(width: 12),
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Text(
                        item.motif.name,
                        style: AppTheme.notoSerif(
                          fontSize: 14.5,
                          fontWeight: FontWeight.bold,
                          color: isDark ? Colors.white : _brownDark,
                        ),
                      ),
                      const SizedBox(height: 2),
                      Row(
                        children: [
                          Icon(
                            Icons.location_on_outlined,
                            size: 11,
                            color: isDark ? Colors.white54 : AppTheme.textMuted,
                          ),
                          const SizedBox(width: 2),
                          Flexible(
                            child: Text(
                              item.motif.originRegion,
                              overflow: TextOverflow.ellipsis,
                              style: AppTheme.inter(
                                fontSize: 11,
                                color: isDark ? Colors.white60 : AppTheme.textMuted,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ],
                  ),
                ),
                Container(
                  padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 5),
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: 0.12),
                    borderRadius: BorderRadius.circular(12),
                  ),
                  child: Text(
                    '$pct%',
                    style: AppTheme.satoshi(
                      fontSize: 14,
                      fontWeight: FontWeight.w800,
                      color: rank == 2 ? const Color(0xFF7D7D7D) : color,
                    ),
                  ),
                ),
              ],
            ),
            const SizedBox(height: 10),
            Stack(
              children: [
                Container(
                  height: 7,
                  decoration: BoxDecoration(
                    color: isDark ? AppTheme.darkBorder : const Color(0xFFF0EBE1),
                    borderRadius: BorderRadius.circular(4),
                  ),
                ),
                FractionallySizedBox(
                  widthFactor: item.score.clamp(0.0, 1.0),
                  child: Container(
                    height: 7,
                    decoration: BoxDecoration(
                      borderRadius: BorderRadius.circular(4),
                      gradient: LinearGradient(
                        colors: [color.withValues(alpha: 0.6), color],
                      ),
                    ),
                  ),
                ),
              ],
            ),
          ],
        ),
      ),
    );
  }

  Widget _buildActionButtons(
    BuildContext context,
    bool isDark,
    MotifSimilarityMatch? top1,
  ) {
    // Saat Bukan Batik (< 30%), tampilkan HANYA tombol "Scan Lagi"
    if (category == ScanResultCategory.notBatik) {
      return Container(
        decoration: BoxDecoration(
          borderRadius: BorderRadius.circular(16),
          gradient: const LinearGradient(colors: [_brickRed, Color(0xFF8E281C)]),
          boxShadow: [
            BoxShadow(
              color: _brickRed.withValues(alpha: 0.35),
              blurRadius: 12,
              offset: const Offset(0, 5),
            ),
          ],
        ),
        child: ElevatedButton.icon(
          onPressed: onScanAgain,
          icon: const Icon(Icons.replay, size: 18, color: Colors.white),
          label: Text(
            'Scan Lagi',
            style: AppTheme.satoshi(
              fontSize: 14,
              fontWeight: FontWeight.bold,
              color: Colors.white,
            ),
          ),
          style: ElevatedButton.styleFrom(
            backgroundColor: Colors.transparent,
            shadowColor: Colors.transparent,
            minimumSize: const Size.fromHeight(52),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
          ),
        ),
      );
    }

    // Mode Praktikum untuk Belum Yakin (30%-50%) atau Batik (>50%)
    if (isPracticeMode) {
      return Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              gradient: const LinearGradient(colors: [_brownDark, _brown]),
              boxShadow: [
                BoxShadow(
                  color: _brown.withValues(alpha: 0.35),
                  blurRadius: 12,
                  offset: const Offset(0, 5),
                ),
              ],
            ),
            child: ElevatedButton.icon(
              onPressed: onScanAgain,
              icon: const Icon(Icons.replay, size: 18, color: AppTheme.accentGold),
              label: Text(
                'Scan Lagi',
                style: AppTheme.satoshi(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.transparent,
                shadowColor: Colors.transparent,
                minimumSize: const Size.fromHeight(52),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              ),
            ),
          ),
          if (onBackToHome != null) ...[
            const SizedBox(height: 8),
            TextButton.icon(
              onPressed: onBackToHome,
              icon: const Icon(Icons.home_outlined, size: 16, color: AppTheme.textSecondary),
              label: Text(
                'Kembali ke Beranda',
                style: AppTheme.inter(
                  fontSize: 13,
                  color: isDark ? Colors.white70 : AppTheme.textSecondary,
                  fontWeight: FontWeight.w600,
                ),
              ),
            ),
          ],
        ],
      );
    }

    // Mode Scan Foto (Universal) untuk 30%-50% dan >50%
    return Column(
      mainAxisSize: MainAxisSize.min,
      children: [
        if (onOpenModule != null && top1 != null)
          Container(
            decoration: BoxDecoration(
              borderRadius: BorderRadius.circular(16),
              gradient: const LinearGradient(colors: [_brownDark, _brown]),
              boxShadow: [
                BoxShadow(
                  color: _brown.withValues(alpha: 0.35),
                  blurRadius: 12,
                  offset: const Offset(0, 5),
                ),
              ],
            ),
            child: ElevatedButton.icon(
              onPressed: onOpenModule,
              icon: const Icon(Icons.menu_book, size: 18, color: AppTheme.accentGold),
              label: Text(
                'Pelajari Modul ${top1.motif.name}',
                style: AppTheme.satoshi(
                  fontSize: 14,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                ),
              ),
              style: ElevatedButton.styleFrom(
                backgroundColor: Colors.transparent,
                shadowColor: Colors.transparent,
                minimumSize: const Size.fromHeight(52),
                shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
              ),
            ),
          ),
        if (onOpenModule != null && top1 != null) const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: onScanAgain,
          icon: const Icon(Icons.replay, size: 16),
          label: Text(
            category == ScanResultCategory.uncertain ? 'Scan Lagi' : 'Pindai Motif Lain',
            style: AppTheme.satoshi(fontSize: 13.5, fontWeight: FontWeight.bold),
          ),
          style: OutlinedButton.styleFrom(
            foregroundColor: isDark ? Colors.white : _brown,
            minimumSize: const Size.fromHeight(48),
            shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
            side: BorderSide(
              color: _accentColor().withValues(alpha: 0.75),
              width: 1.4,
            ),
          ),
        ),
      ],
    );
  }
}

/// Pola batik Kawung (empat elips membentuk bunga) yang berulang.
class _SheetKawungPainter extends CustomPainter {
  final Color color;
  final double cell;
  const _SheetKawungPainter({required this.color, this.cell = 48});

  @override
  void paint(Canvas canvas, Size size) {
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.2;
    final dot = Paint()
      ..color = color
      ..style = PaintingStyle.fill;

    for (double y = 0; y < size.height + cell; y += cell) {
      for (double x = 0; x < size.width + cell; x += cell) {
        canvas.save();
        canvas.translate(x, y);
        for (var i = 0; i < 4; i++) {
          canvas.save();
          canvas.rotate(i * math.pi / 2);
          canvas.drawOval(
            Rect.fromCenter(
              center: Offset(0, -cell * 0.25),
              width: cell * 0.3,
              height: cell * 0.5,
            ),
            stroke,
          );
          canvas.restore();
        }
        canvas.drawCircle(Offset.zero, 2.2, dot);
        canvas.restore();
      }
    }
  }

  @override
  bool shouldRepaint(covariant _SheetKawungPainter old) =>
      old.color != color || old.cell != cell;
}

/// Background header: cokelat tua penuh sampai bawah kartu utama, lalu memudar ke warna sheet.
class _SheetHeaderPainter extends CustomPainter {
  final Color top;
  final Color mid;
  final Color bottom;
  final Color pattern;
  final double fadeHeight;

  const _SheetHeaderPainter({
    required this.top,
    required this.mid,
    required this.bottom,
    required this.pattern,
    this.fadeHeight = 28,
  });

  @override
  void paint(Canvas canvas, Size size) {
    if (size.height <= 0) return;
    final rect = Offset.zero & size;
    final f = ((size.height - fadeHeight) / size.height).clamp(0.0, 1.0);
    final span = 1.0 - f;

    canvas.drawRect(
      rect,
      Paint()
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: [
            top,
            mid,
            Color.lerp(mid, bottom, 0.4)!,
            Color.lerp(mid, bottom, 0.75)!,
            bottom,
          ],
          stops: [0.0, f, f + span * 0.35, f + span * 0.7, 1.0],
        ).createShader(rect),
    );

    canvas.saveLayer(rect, Paint());
    _SheetKawungPainter(color: pattern, cell: 48).paint(canvas, size);
    canvas.drawRect(
      rect,
      Paint()
        ..blendMode = BlendMode.dstIn
        ..shader = LinearGradient(
          begin: Alignment.topCenter,
          end: Alignment.bottomCenter,
          colors: const [Colors.white, Colors.white, Color(0x00FFFFFF)],
          stops: [0.0, f, 1.0],
        ).createShader(rect),
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant _SheetHeaderPainter old) =>
      old.top != top ||
      old.mid != mid ||
      old.bottom != bottom ||
      old.pattern != pattern ||
      old.fadeHeight != fadeHeight;
}
