import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../core/theme/app_theme.dart';
import '../providers/sync_provider.dart';

/// Overlay global non-blocking yang menampilkan toast singkat (3 detik)
/// saat aplikasi dibuka/masuk mode offline atau saat koneksi kembali online.
class KbConnectivityOverlay extends StatefulWidget {
  final Widget child;

  const KbConnectivityOverlay({super.key, required this.child});

  @override
  State<KbConnectivityOverlay> createState() => _KbConnectivityOverlayState();
}

class _KbConnectivityOverlayState extends State<KbConnectivityOverlay> {
  int _lastSeenTransition = 0;
  bool _showTransientToast = false;
  bool _transientIsOnline = false;
  Timer? _toastTimer;

  @override
  void dispose() {
    _toastTimer?.cancel();
    super.dispose();
  }

  void _scheduleToast({required bool isOnline}) {
    _toastTimer?.cancel();
    _showTransientToast = true;
    _transientIsOnline = isOnline;
    _toastTimer = Timer(const Duration(seconds: 3), () {
      if (mounted) {
        setState(() => _showTransientToast = false);
      }
    });
  }

  @override
  Widget build(BuildContext context) {
    final sync = context.watch<SyncProvider>();

    if (sync.connectivityTransitionCount != _lastSeenTransition) {
      _lastSeenTransition = sync.connectivityTransitionCount;
      if (sync.isOffline) {
        _scheduleToast(isOnline: false);
      } else if (sync.lastTransitionWasReconnect) {
        _scheduleToast(isOnline: true);
      }
    }

    return Stack(
      children: [
        widget.child,
        Positioned(
          top: 0,
          left: 16,
          right: 16,
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Align(
                alignment: Alignment.topCenter,
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 280),
                  switchInCurve: Curves.easeOutCubic,
                  switchOutCurve: Curves.easeInCubic,
                  transitionBuilder: (child, anim) => SlideTransition(
                    position: Tween<Offset>(
                      begin: const Offset(0, -0.35),
                      end: Offset.zero,
                    ).animate(anim),
                    child: FadeTransition(opacity: anim, child: child),
                  ),
                  child: !_showTransientToast
                      ? const SizedBox.shrink()
                      : Material(
                          key: ValueKey<String>(
                            _transientIsOnline ? 'toast_on' : 'toast_off',
                          ),
                          color: Colors.transparent,
                          child: _buildToastPill(isOnline: _transientIsOnline),
                        ),
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildToastPill({required bool isOnline}) {
    final bgColor = isOnline ? const Color(0xFF1F4E32) : const Color(0xFF3E2418);
    final borderColor =
        isOnline ? const Color(0xFF66BB6A) : AppTheme.secondary;
    final icon = isOnline ? Icons.wifi_rounded : Icons.wifi_off_rounded;
    final text = isOnline
        ? 'Kembali online · Menyinkronkan data...'
        : 'Mode Offline · Materi & AI tetap aktif';

    return Container(
      constraints: const BoxConstraints(maxWidth: 360),
      padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 9),
      decoration: BoxDecoration(
        color: bgColor.withValues(alpha: 0.95),
        borderRadius: BorderRadius.circular(24),
        border: Border.all(color: borderColor.withValues(alpha: 0.75), width: 1),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.18),
            blurRadius: 12,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: Row(
        mainAxisSize: MainAxisSize.min,
        children: [
          Icon(icon, size: 16, color: borderColor),
          const SizedBox(width: 8),
          Flexible(
            child: Text(
              text,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTheme.inter(
                fontSize: 12,
                fontWeight: FontWeight.w600,
                color: Colors.white,
              ),
            ),
          ),
        ],
      ),
    );
  }
}
