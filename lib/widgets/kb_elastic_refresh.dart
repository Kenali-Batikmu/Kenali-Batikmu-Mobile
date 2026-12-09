import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:provider/provider.dart';

import '../core/theme/app_theme.dart';
import '../providers/app_provider.dart';

/// Pembungkus pull-to-refresh elastis yang ringan dan selaras dengan tema Kenali Batikmu.
/// Mendukung scroll physics membal (BouncingScrollPhysics) tanpa glow biru bawaan Android.
class KbElasticRefresh extends StatefulWidget {
  final Widget child;
  final Future<void> Function() onRefresh;
  final double topOffset;
  final double triggerDistance;

  const KbElasticRefresh({
    super.key,
    required this.child,
    required this.onRefresh,
    this.topOffset = 12.0,
    this.triggerDistance = 68.0,
  });

  /// Helper terpadu untuk menyegarkan data melalui [AppProvider] dan memberi
  /// umpan balik singkat sesuai status koneksi (online atau mode offline).
  static Future<void> runAppRefresh(BuildContext context) async {
    final provider = context.read<AppProvider>();
    final messenger = ScaffoldMessenger.maybeOf(context);
    final outcome = await provider.refreshAppData();
    if (!context.mounted || messenger == null) return;

    messenger
      ..hideCurrentSnackBar()
      ..showSnackBar(
        SnackBar(
          content: Row(
            children: [
              Icon(
                outcome.isOnline
                    ? Icons.cloud_done_rounded
                    : Icons.wifi_off_rounded,
                size: 16,
                color: outcome.isOnline
                    ? AppTheme.secondaryLight
                    : const Color(0xFFFFD180),
              ),
              const SizedBox(width: 8),
              Expanded(
                child: Text(
                  outcome.message,
                  style: AppTheme.inter(fontSize: 12.5, color: Colors.white),
                ),
              ),
            ],
          ),
          duration: const Duration(seconds: 2),
          behavior: SnackBarBehavior.floating,
          backgroundColor: const Color(0xFF3E2418),
          shape: RoundedRectangleBorder(
            borderRadius: BorderRadius.circular(12),
          ),
        ),
      );
  }

  @override
  State<KbElasticRefresh> createState() => _KbElasticRefreshState();
}

class _KbElasticRefreshState extends State<KbElasticRefresh>
    with SingleTickerProviderStateMixin {
  late final AnimationController _spinController;
  double _pullExtent = 0.0;
  bool _isArmed = false;
  bool _isRefreshing = false;

  @override
  void initState() {
    super.initState();
    _spinController = AnimationController(
      vsync: this,
      duration: const Duration(milliseconds: 850),
    );
  }

  @override
  void dispose() {
    _spinController.dispose();
    super.dispose();
  }

  Future<void> _executeRefresh() async {
    if (_isRefreshing) return;
    setState(() {
      _isRefreshing = true;
      _pullExtent = widget.triggerDistance;
    });
    _spinController.repeat();

    final startedAt = DateTime.now();
    try {
      await widget.onRefresh();
    } finally {
      final elapsed = DateTime.now().difference(startedAt);
      if (elapsed < const Duration(milliseconds: 450)) {
        await Future<void>.delayed(
          const Duration(milliseconds: 450) - elapsed,
        );
      }
      if (mounted) {
        _spinController.stop();
        _spinController.reset();
        setState(() {
          _isRefreshing = false;
          _isArmed = false;
          _pullExtent = 0.0;
        });
      }
    }
  }

  bool _handleScrollNotification(ScrollNotification notification) {
    if (notification.depth != 0 || notification.metrics.axis != Axis.vertical) {
      return false;
    }

    if (_isRefreshing) return false;

    final pixels = notification.metrics.pixels;
    final minExtent = notification.metrics.minScrollExtent;

    if (notification is ScrollUpdateNotification) {
      if (pixels < minExtent) {
        final nextPull = (minExtent - pixels).clamp(0.0, 112.0);
        final nextArmed = nextPull >= widget.triggerDistance;
        if (nextArmed && !_isArmed) {
          HapticFeedback.lightImpact();
        }
        setState(() {
          _pullExtent = nextPull;
          _isArmed = nextArmed;
        });
        if (nextArmed && notification.dragDetails == null) {
          unawaited(_executeRefresh());
        }
      } else if (_pullExtent > 0) {
        setState(() {
          _pullExtent = 0.0;
          _isArmed = false;
        });
      }
    } else if (notification is ScrollEndNotification) {
      if (_isArmed) {
        unawaited(_executeRefresh());
      } else if (_pullExtent > 0) {
        setState(() {
          _pullExtent = 0.0;
          _isArmed = false;
        });
      }
    }
    return false;
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final progress = (_pullExtent / widget.triggerDistance).clamp(0.0, 1.0);
    final showIndicator = _isRefreshing || _pullExtent > 6.0;

    return NotificationListener<OverscrollIndicatorNotification>(
      onNotification: (overscroll) {
        overscroll.disallowIndicator();
        return true;
      },
      child: NotificationListener<ScrollNotification>(
        onNotification: _handleScrollNotification,
        child: Stack(
          children: [
            widget.child,
            if (showIndicator)
              Positioned(
                top: widget.topOffset + (progress * 18.0),
                left: 0,
                right: 0,
                child: IgnorePointer(
                  child: Center(
                    child: AnimatedScale(
                      scale: _isRefreshing ? 1.0 : (0.78 + 0.22 * progress),
                      duration: const Duration(milliseconds: 120),
                      curve: Curves.easeOutBack,
                      child: AnimatedOpacity(
                        opacity: _isRefreshing
                            ? 1.0
                            : (progress * 1.15).clamp(0.0, 1.0),
                        duration: const Duration(milliseconds: 120),
                        child: Container(
                          padding: const EdgeInsets.symmetric(
                            horizontal: 14,
                            vertical: 8,
                          ),
                          decoration: BoxDecoration(
                            color: isDark
                                ? AppTheme.darkCard
                                : const Color(0xFFFFFDF8),
                            borderRadius: BorderRadius.circular(24),
                            border: Border.all(
                              color: (_isArmed || _isRefreshing)
                                  ? AppTheme.secondary
                                  : (isDark
                                        ? AppTheme.darkBorder
                                        : const Color(0xFFE5D3B8)),
                              width: 1.2,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: Colors.black.withValues(alpha: 0.10),
                                blurRadius: 12,
                                offset: const Offset(0, 4),
                              ),
                            ],
                          ),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              _isRefreshing
                                  ? RotationTransition(
                                      turns: _spinController,
                                      child: const Icon(
                                        Icons.sync_rounded,
                                        size: 17,
                                        color: AppTheme.primary,
                                      ),
                                    )
                                  : Transform.rotate(
                                      angle: progress * math.pi,
                                      child: Icon(
                                        _isArmed
                                            ? Icons.autorenew_rounded
                                            : Icons.arrow_downward_rounded,
                                        size: 17,
                                        color: _isArmed
                                            ? AppTheme.secondaryDark
                                            : AppTheme.primary,
                                      ),
                                    ),
                              const SizedBox(width: 8),
                              Text(
                                _isRefreshing
                                    ? 'Menyegarkan...'
                                    : (_isArmed
                                          ? 'Lepas untuk segarkan'
                                          : 'Tarik untuk segarkan'),
                                style: AppTheme.inter(
                                  fontSize: 12,
                                  fontWeight: FontWeight.w600,
                                  color: isDark
                                      ? Colors.white
                                      : AppTheme.textPrimary,
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}
