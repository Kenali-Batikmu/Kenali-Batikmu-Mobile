import 'package:flutter/material.dart';

import '../../core/theme/app_theme.dart';
import '../../models/app_models.dart';

/// Halaman hasil kuis teori yang menampilkan ucapan kelulusan/motivasi,
/// skor melingkar, statistik pengerjaan, progres modul, serta navigasi ke pembahasan.
class QuizResultScreen extends StatelessWidget {
  final ModuleModel module;
  final int score;
  final int correctCount;
  final int totalQuestions;
  final Duration elapsed;
  final bool passed;
  final int moduleProgressPercent;
  final VoidCallback onReviewAnswers;
  final VoidCallback onRetryQuiz;
  final VoidCallback onBackToMenu;

  const QuizResultScreen({
    super.key,
    required this.module,
    required this.score,
    required this.correctCount,
    required this.totalQuestions,
    required this.elapsed,
    required this.passed,
    required this.moduleProgressPercent,
    required this.onReviewAnswers,
    required this.onRetryQuiz,
    required this.onBackToMenu,
  });

  String _formatDuration(Duration duration) {
    final totalSeconds = duration.inSeconds.clamp(0, 35999);
    final minutes = (totalSeconds ~/ 60).toString().padLeft(2, '0');
    final seconds = (totalSeconds % 60).toString().padLeft(2, '0');
    return '$minutes:$seconds';
  }

  String _motivationBadgeText() {
    if (score >= 90) return 'Luar Biasa! Pertahankan!';
    if (passed) return 'Hebat! Kamu Lulus!';
    if (score >= 50) return 'Sedikit Lagi! Ayo Coba Lagi';
    return 'Yuk Baca Materinya Lagi!';
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final wrongCount = (totalQuestions - correctCount).clamp(0, totalQuestions);
    final bgColor = isDark ? AppTheme.darkBackground : AppTheme.background;
    final cardBg = isDark ? AppTheme.darkSurface : Colors.white;
    final borderColor = isDark ? AppTheme.darkBorder : AppTheme.border;
    final accentColor = passed ? AppTheme.primary : const Color(0xFFB85D19);
    final ringColor = passed ? AppTheme.primary : const Color(0xFFD97706);

    return Scaffold(
      backgroundColor: bgColor,
      appBar: AppBar(
        backgroundColor: isDark ? AppTheme.darkSurface : Colors.white,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.chevron_left_rounded, size: 28),
          color: isDark ? Colors.white : AppTheme.textPrimary,
          onPressed: onReviewAnswers,
        ),
        title: Column(
          children: [
            Text(
              'KENALI BATIKMU',
              style: AppTheme.satoshi(
                fontSize: 10,
                fontWeight: FontWeight.bold,
                letterSpacing: 1.2,
                color: AppTheme.primary,
              ),
            ),
            Text(
              '${module.headerTitle} - Hasil Kuis',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTheme.satoshi(
                fontSize: 16,
                fontWeight: FontWeight.bold,
                color: isDark ? Colors.white : AppTheme.textPrimary,
              ),
            ),
          ],
        ),
        centerTitle: true,
      ),
      body: SafeArea(
        top: false,
        child: Column(
          children: [
            Expanded(
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics(),
                ),
                padding: const EdgeInsets.fromLTRB(20, 18, 20, 16),
                child: Column(
                  children: [
                    _HeroOutcomeHeader(
                      passed: passed,
                      passingScore: module.passingScore,
                      isDark: isDark,
                    ),
                    const SizedBox(height: 18),

                    // Kartu Skor Melingkar
                    Container(
                      width: double.infinity,
                      padding: const EdgeInsets.symmetric(
                        horizontal: 20,
                        vertical: 22,
                      ),
                      decoration: BoxDecoration(
                        color: cardBg,
                        borderRadius: BorderRadius.circular(22),
                        border: Border.all(color: borderColor),
                        boxShadow: [
                          BoxShadow(
                            color: Colors.black.withValues(alpha: 0.05),
                            blurRadius: 14,
                            offset: const Offset(0, 6),
                          ),
                        ],
                      ),
                      child: Column(
                        children: [
                          TweenAnimationBuilder<double>(
                            tween: Tween(
                              begin: 0.0,
                              end: (score / 100).clamp(0.0, 1.0),
                            ),
                            duration: const Duration(milliseconds: 850),
                            curve: Curves.easeOutCubic,
                            builder: (context, animValue, _) {
                              return SizedBox(
                                width: 132,
                                height: 132,
                                child: Stack(
                                  alignment: Alignment.center,
                                  children: [
                                    SizedBox(
                                      width: 132,
                                      height: 132,
                                      child: CircularProgressIndicator(
                                        value: animValue,
                                        strokeWidth: 11,
                                        strokeCap: StrokeCap.round,
                                        backgroundColor: isDark
                                            ? AppTheme.darkBorder
                                            : const Color(0xFFEDE4D7),
                                        valueColor:
                                            AlwaysStoppedAnimation<Color>(
                                          ringColor,
                                        ),
                                      ),
                                    ),
                                    Column(
                                      mainAxisSize: MainAxisSize.min,
                                      children: [
                                        Text(
                                          'NILAI',
                                          style: AppTheme.inter(
                                            fontSize: 11,
                                            fontWeight: FontWeight.w700,
                                            letterSpacing: 1.0,
                                            color: isDark
                                                ? Colors.white60
                                                : AppTheme.textMuted,
                                          ),
                                        ),
                                        Text(
                                          '$score',
                                          style: AppTheme.satoshi(
                                            fontSize: 38,
                                            fontWeight: FontWeight.w800,
                                            height: 1.08,
                                            color: isDark
                                                ? Colors.white
                                                : AppTheme.textPrimary,
                                          ),
                                        ),
                                        Text(
                                          'dari 100',
                                          style: AppTheme.inter(
                                            fontSize: 12,
                                            color: isDark
                                                ? Colors.white60
                                                : AppTheme.textSecondary,
                                          ),
                                        ),
                                      ],
                                    ),
                                  ],
                                ),
                              );
                            },
                          ),
                          const SizedBox(height: 14),
                          Text(
                            'Skor Kamu',
                            style: AppTheme.satoshi(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              color: isDark
                                  ? Colors.white
                                  : AppTheme.textPrimary,
                            ),
                          ),
                          const SizedBox(height: 8),
                          Container(
                            padding: const EdgeInsets.symmetric(
                              horizontal: 14,
                              vertical: 6,
                            ),
                            decoration: BoxDecoration(
                              color: accentColor.withValues(alpha: 0.12),
                              borderRadius: BorderRadius.circular(20),
                            ),
                            child: Text(
                              _motivationBadgeText(),
                              style: AppTheme.inter(
                                fontSize: 12,
                                fontWeight: FontWeight.w700,
                                color: accentColor,
                              ),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 20),

                    // Statistik Kuis (Grid 2x2)
                    Align(
                      alignment: Alignment.centerLeft,
                      child: Text(
                        'Statistik Kuis',
                        style: AppTheme.satoshi(
                          fontSize: 16,
                          fontWeight: FontWeight.bold,
                          color: isDark ? Colors.white : AppTheme.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(height: 12),
                    Row(
                      children: [
                        Expanded(
                          child: _StatMiniCard(
                            icon: Icons.check_circle_outline_rounded,
                            iconColor: AppTheme.success,
                            label: 'Jawaban Benar',
                            value: '$correctCount Soal',
                            dotColor: AppTheme.success,
                            isDark: isDark,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _StatMiniCard(
                            icon: Icons.cancel_outlined,
                            iconColor: AppTheme.error,
                            label: 'Jawaban Salah',
                            value: '$wrongCount Soal',
                            dotColor: AppTheme.error,
                            isDark: isDark,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    Row(
                      children: [
                        Expanded(
                          child: _StatMiniCard(
                            icon: Icons.schedule_rounded,
                            iconColor: AppTheme.tertiary,
                            label: 'Waktu',
                            value: '${_formatDuration(elapsed)} menit',
                            isDark: isDark,
                          ),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: _StatMiniCard(
                            icon: Icons.track_changes_rounded,
                            iconColor: AppTheme.secondaryDark,
                            label: 'Akurasi',
                            value: '$score%',
                            isDark: isDark,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // Kartu Progres Modul (disesuaikan dengan fitur aplikasi)
                    _ModuleProgressBanner(
                      moduleTitle: module.title.replaceAll('\n', ' '),
                      progressPercent: moduleProgressPercent,
                      passed: passed,
                      isDark: isDark,
                    ),
                  ],
                ),
              ),
            ),

            // Area Tombol Aksi Bawah
            Container(
              padding: const EdgeInsets.fromLTRB(20, 12, 20, 18),
              decoration: BoxDecoration(
                color: cardBg,
                border: Border(top: BorderSide(color: borderColor)),
              ),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  SizedBox(
                    width: double.infinity,
                    height: 50,
                    child: ElevatedButton(
                      onPressed: onReviewAnswers,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: AppTheme.primaryDark,
                        foregroundColor: Colors.white,
                        elevation: 0,
                        shape: RoundedRectangleBorder(
                          borderRadius: BorderRadius.circular(14),
                        ),
                      ),
                      child: Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Text(
                            'Lihat Pembahasan',
                            style: AppTheme.satoshi(
                              fontSize: 15,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                          const SizedBox(width: 8),
                          const Icon(
                            Icons.arrow_circle_right_rounded,
                            size: 20,
                            color: AppTheme.secondaryLight,
                          ),
                        ],
                      ),
                    ),
                  ),
                  const SizedBox(height: 10),
                  Row(
                    children: [
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: onRetryQuiz,
                          icon: Icon(
                            Icons.refresh_rounded,
                            size: 18,
                            color: isDark ? AppTheme.secondaryLight : AppTheme.primary,
                          ),
                          label: Text(
                            'Ulangi Kuis',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTheme.satoshi(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              color: isDark ? AppTheme.secondaryLight : AppTheme.primary,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(46),
                            side: BorderSide(
                              color: isDark ? AppTheme.secondaryLight : AppTheme.primary,
                            ),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                        ),
                      ),
                      const SizedBox(width: 10),
                      Expanded(
                        child: OutlinedButton.icon(
                          onPressed: onBackToMenu,
                          icon: Icon(
                            Icons.home_outlined,
                            size: 18,
                            color: isDark ? Colors.white70 : AppTheme.textPrimary,
                          ),
                          label: Text(
                            'Ke Menu Modul',
                            maxLines: 1,
                            overflow: TextOverflow.ellipsis,
                            style: AppTheme.satoshi(
                              fontSize: 13,
                              fontWeight: FontWeight.bold,
                              color: isDark ? Colors.white70 : AppTheme.textPrimary,
                            ),
                          ),
                          style: OutlinedButton.styleFrom(
                            minimumSize: const Size.fromHeight(46),
                            side: BorderSide(color: borderColor),
                            shape: RoundedRectangleBorder(
                              borderRadius: BorderRadius.circular(14),
                            ),
                          ),
                        ),
                      ),
                    ],
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _HeroOutcomeHeader extends StatelessWidget {
  final bool passed;
  final int passingScore;
  final bool isDark;

  const _HeroOutcomeHeader({
    required this.passed,
    required this.passingScore,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    return Column(
      children: [
        Stack(
          alignment: Alignment.center,
          children: [
            Container(
              width: 84,
              height: 84,
              decoration: BoxDecoration(
                shape: BoxShape.circle,
                gradient: LinearGradient(
                  colors: passed
                      ? const [Color(0xFFE4BA73), Color(0xFFD49B45)]
                      : const [Color(0xFFF3B574), Color(0xFFD97706)],
                  begin: Alignment.topLeft,
                  end: Alignment.bottomRight,
                ),
                boxShadow: [
                  BoxShadow(
                    color: (passed ? AppTheme.secondary : const Color(0xFFD97706))
                        .withValues(alpha: 0.30),
                    blurRadius: 18,
                    offset: const Offset(0, 6),
                  ),
                ],
              ),
              child: Icon(
                passed ? Icons.emoji_events_rounded : Icons.menu_book_rounded,
                size: 42,
                color: Colors.white,
              ),
            ),
            if (passed) ...[
              const Positioned(
                top: 4,
                right: 2,
                child: Icon(Icons.auto_awesome, size: 18, color: AppTheme.secondary),
              ),
              const Positioned(
                bottom: 6,
                left: 2,
                child: Icon(Icons.star_rounded, size: 16, color: AppTheme.secondary),
              ),
            ],
          ],
        ),
        const SizedBox(height: 14),
        Text(
          passed ? 'Selamat! Kamu Lulus' : 'Tetap Semangat! Belajar Lagi',
          textAlign: TextAlign.center,
          style: AppTheme.notoSerif(
            fontSize: 22,
            fontWeight: FontWeight.bold,
            color: isDark ? Colors.white : AppTheme.textPrimary,
          ),
        ),
        const SizedBox(height: 6),
        Text(
          passed
              ? 'Kuis Teori Berhasil Diselesaikan!'
              : 'Skor minimal kelulusan di atas $passingScore%. Yuk pelajari materinya lagi!',
          textAlign: TextAlign.center,
          style: AppTheme.inter(
            fontSize: 13,
            color: isDark ? Colors.white70 : AppTheme.textSecondary,
          ),
        ),
      ],
    );
  }
}

class _StatMiniCard extends StatelessWidget {
  final IconData icon;
  final Color iconColor;
  final String label;
  final String value;
  final Color? dotColor;
  final bool isDark;

  const _StatMiniCard({
    required this.icon,
    required this.iconColor,
    required this.label,
    required this.value,
    this.dotColor,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    return Container(
      padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 12),
      decoration: BoxDecoration(
        color: isDark ? AppTheme.darkSurface : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark ? AppTheme.darkBorder : AppTheme.border,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 36,
            height: 36,
            decoration: BoxDecoration(
              color: iconColor.withValues(alpha: 0.12),
              borderRadius: BorderRadius.circular(10),
            ),
            child: Icon(icon, size: 19, color: iconColor),
          ),
          const SizedBox(width: 10),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(
                  label,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                  style: AppTheme.inter(
                    fontSize: 11,
                    color: isDark ? Colors.white60 : AppTheme.textSecondary,
                  ),
                ),
                const SizedBox(height: 3),
                Row(
                  children: [
                    if (dotColor != null) ...[
                      Icon(Icons.circle, size: 8, color: dotColor),
                      const SizedBox(width: 5),
                    ],
                    Expanded(
                      child: Text(
                        value,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTheme.satoshi(
                          fontSize: 13.5,
                          fontWeight: FontWeight.bold,
                          color: isDark ? Colors.white : AppTheme.textPrimary,
                        ),
                      ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class _ModuleProgressBanner extends StatelessWidget {
  final String moduleTitle;
  final int progressPercent;
  final bool passed;
  final bool isDark;

  const _ModuleProgressBanner({
    required this.moduleTitle,
    required this.progressPercent,
    required this.passed,
    required this.isDark,
  });

  @override
  Widget build(BuildContext context) {
    final barFill = passed ? AppTheme.secondary : AppTheme.primary;
    return Container(
      width: double.infinity,
      padding: const EdgeInsets.all(14),
      decoration: BoxDecoration(
        color: isDark ? AppTheme.darkSurface : Colors.white,
        borderRadius: BorderRadius.circular(16),
        border: Border.all(
          color: isDark ? AppTheme.darkBorder : AppTheme.border,
        ),
      ),
      child: Row(
        children: [
          Container(
            width: 38,
            height: 38,
            decoration: BoxDecoration(
              color: AppTheme.secondary.withValues(alpha: 0.15),
              borderRadius: BorderRadius.circular(10),
            ),
            child: const Icon(
              Icons.stars_rounded,
              color: AppTheme.secondaryDark,
              size: 22,
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    Expanded(
                      child: Text(
                        'Progres $moduleTitle',
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                        style: AppTheme.satoshi(
                          fontSize: 13,
                          fontWeight: FontWeight.bold,
                          color: isDark ? Colors.white : AppTheme.textPrimary,
                        ),
                      ),
                    ),
                    const SizedBox(width: 8),
                    Text(
                      '$progressPercent%',
                      style: AppTheme.inter(
                        fontSize: 12,
                        fontWeight: FontWeight.bold,
                        color: barFill,
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 8),
                ClipRRect(
                  borderRadius: BorderRadius.circular(4),
                  child: LinearProgressIndicator(
                    value: (progressPercent / 100).clamp(0.0, 1.0),
                    minHeight: 7,
                    backgroundColor:
                        isDark ? AppTheme.darkBorder : const Color(0xFFEDE4D7),
                    valueColor: AlwaysStoppedAnimation<Color>(barFill),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}
