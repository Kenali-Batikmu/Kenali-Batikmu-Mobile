import 'dart:async';

import 'package:flutter/material.dart';
import 'package:video_player/video_player.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/youtube_link.dart';
import 'inline_youtube_player.dart';

/// Pemutar video native beraksen tema Batik untuk berkas MP4 Google Drive.
///
/// Menggunakan `video_player` (ExoPlayer di Android) dengan kontrol kustom
/// yang rapi (Play/Pause, -10d/+10d, bilah progres emas, kecepatan putar,
/// dan tombol kembali). Bila pemutaran langsung gagal, otomatis beralih ke
/// pemutar WebView `/preview` sebagai cadangan.
class NativeDriveVideoPlayer extends StatefulWidget {
  final String fileId;
  final String title;
  final VoidCallback onBack;

  const NativeDriveVideoPlayer({
    super.key,
    required this.fileId,
    required this.title,
    required this.onBack,
  });

  @override
  State<NativeDriveVideoPlayer> createState() => _NativeDriveVideoPlayerState();
}

class _NativeDriveVideoPlayerState extends State<NativeDriveVideoPlayer> {
  VideoPlayerController? _controller;
  bool _isInitializing = true;
  bool _fallbackToWebView = false;
  bool _showControls = true;
  bool _isMuted = false;
  double _playbackSpeed = 1.0;
  Timer? _hideTimer;

  @override
  void initState() {
    super.initState();
    _initPlayer();
  }

  Future<void> _initPlayer() async {
    final controller = VideoPlayerController.networkUrl(
      YoutubeLink.driveDirectStreamUri(widget.fileId),
    );
    _controller = controller;

    try {
      await controller.initialize();
      if (!mounted) return;
      controller.addListener(_onPlayerTick);
      await controller.play();
      setState(() => _isInitializing = false);
      _scheduleAutoHide();
    } catch (_) {
      if (!mounted) return;
      await controller.dispose();
      _controller = null;
      setState(() {
        _isInitializing = false;
        _fallbackToWebView = true;
      });
    }
  }

  void _onPlayerTick() {
    if (!mounted) return;
    setState(() {});
  }

  void _scheduleAutoHide() {
    _hideTimer?.cancel();
    final isPlaying = _controller?.value.isPlaying ?? false;
    if (!isPlaying) return;
    _hideTimer = Timer(const Duration(seconds: 3), () {
      if (mounted && (_controller?.value.isPlaying ?? false)) {
        setState(() => _showControls = false);
      }
    });
  }

  void _toggleControls() {
    setState(() => _showControls = !_showControls);
    if (_showControls) _scheduleAutoHide();
  }

  Future<void> _togglePlayPause() async {
    final c = _controller;
    if (c == null) return;
    if (c.value.isPlaying) {
      await c.pause();
      _hideTimer?.cancel();
      if (mounted) setState(() => _showControls = true);
    } else {
      await c.play();
      _scheduleAutoHide();
    }
  }

  Future<void> _seekRelative(Duration offset) async {
    final c = _controller;
    if (c == null) return;
    final current = c.value.position;
    final total = c.value.duration;
    var target = current + offset;
    if (target < Duration.zero) target = Duration.zero;
    if (target > total) target = total;
    await c.seekTo(target);
    _scheduleAutoHide();
  }

  Future<void> _toggleMute() async {
    final c = _controller;
    if (c == null) return;
    final nextMuted = !_isMuted;
    await c.setVolume(nextMuted ? 0.0 : 1.0);
    if (mounted) setState(() => _isMuted = nextMuted);
    _scheduleAutoHide();
  }

  Future<void> _cycleSpeed() async {
    final c = _controller;
    if (c == null) return;
    const speeds = [1.0, 1.25, 1.5, 2.0];
    final nextIndex = (speeds.indexOf(_playbackSpeed) + 1) % speeds.length;
    final nextSpeed = speeds[nextIndex];
    await c.setPlaybackSpeed(nextSpeed);
    if (mounted) setState(() => _playbackSpeed = nextSpeed);
    _scheduleAutoHide();
  }

  String _formatDuration(Duration d) {
    final totalSeconds = d.inSeconds;
    final hours = totalSeconds ~/ 3600;
    final minutes = (totalSeconds % 3600) ~/ 60;
    final seconds = totalSeconds % 60;
    final mm = minutes.toString().padLeft(hours > 0 ? 2 : 1, '0');
    final ss = seconds.toString().padLeft(2, '0');
    if (hours > 0) return '$hours:$mm:$ss';
    return '$mm:$ss';
  }

  @override
  void dispose() {
    _hideTimer?.cancel();
    _controller?.removeListener(_onPlayerTick);
    _controller?.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    if (_fallbackToWebView) {
      return Column(
        children: [
          _buildTopBar(alwaysVisible: true),
          Expanded(
            child: InlineYoutubePlayer(
              videoId: widget.fileId,
              title: widget.title,
              fill: true,
              autoplay: true,
            ),
          ),
        ],
      );
    }

    final controller = _controller;
    final value = controller?.value;
    final isInitialized = value?.isInitialized ?? false;
    final isPlaying = value?.isPlaying ?? false;
    final isBuffering = value?.isBuffering ?? false;
    final position = value?.position ?? Duration.zero;
    final duration = value?.duration ?? Duration.zero;
    final maxMs = duration.inMilliseconds > 0 ? duration.inMilliseconds : 1;
    final posMs = position.inMilliseconds.clamp(0, maxMs);

    return GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTap: _toggleControls,
      child: Stack(
        fit: StackFit.expand,
        children: [
          // Video Frame
          Center(
            child: isInitialized
                ? AspectRatio(
                    aspectRatio: value!.aspectRatio,
                    child: VideoPlayer(controller!),
                  )
                : const SizedBox.shrink(),
          ),

          // Loading / Buffering indicator
          if (_isInitializing || isBuffering)
            const Center(
              child: CircularProgressIndicator(
                color: AppTheme.secondary,
                strokeWidth: 3,
              ),
            ),

          // Controls Overlay
          AnimatedOpacity(
            opacity: _showControls || _isInitializing ? 1.0 : 0.0,
            duration: const Duration(milliseconds: 220),
            child: IgnorePointer(
              ignoring: !_showControls && !_isInitializing,
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.72),
                      Colors.black.withValues(alpha: 0.18),
                      Colors.black.withValues(alpha: 0.18),
                      Colors.black.withValues(alpha: 0.82),
                    ],
                    stops: const [0.0, 0.25, 0.72, 1.0],
                  ),
                ),
                child: SafeArea(
                  child: Column(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      _buildTopBar(),
                      if (isInitialized)
                        Row(
                          mainAxisAlignment: MainAxisAlignment.center,
                          children: [
                            _buildCircleControl(
                              icon: Icons.replay_10_rounded,
                              size: 46,
                              iconSize: 24,
                              onTap: () =>
                                  _seekRelative(const Duration(seconds: -10)),
                            ),
                            const SizedBox(width: 28),
                            _buildPlayPauseButton(isPlaying),
                            const SizedBox(width: 28),
                            _buildCircleControl(
                              icon: Icons.forward_10_rounded,
                              size: 46,
                              iconSize: 24,
                              onTap: () =>
                                  _seekRelative(const Duration(seconds: 10)),
                            ),
                          ],
                        )
                      else
                        const SizedBox.shrink(),
                      if (isInitialized)
                        Padding(
                          padding: const EdgeInsets.fromLTRB(16, 0, 16, 10),
                          child: Column(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              SliderTheme(
                                data: SliderTheme.of(context).copyWith(
                                  activeTrackColor: AppTheme.secondary,
                                  inactiveTrackColor:
                                      Colors.white.withValues(alpha: 0.28),
                                  thumbColor: AppTheme.secondaryLight,
                                  overlayColor:
                                      AppTheme.secondary.withValues(alpha: 0.2),
                                  trackHeight: 3.5,
                                  thumbShape: const RoundSliderThumbShape(
                                    enabledThumbRadius: 7,
                                  ),
                                ),
                                child: Slider(
                                  min: 0,
                                  max: maxMs.toDouble(),
                                  value: posMs.toDouble(),
                                  onChanged: (v) {
                                    controller?.seekTo(
                                      Duration(milliseconds: v.round()),
                                    );
                                    _scheduleAutoHide();
                                  },
                                ),
                              ),
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 6),
                                child: Row(
                                  children: [
                                    Text(
                                      '${_formatDuration(position)} / ${_formatDuration(duration)}',
                                      style: AppTheme.inter(
                                        fontSize: 12,
                                        fontWeight: FontWeight.w600,
                                        color: Colors.white,
                                      ),
                                    ),
                                    const Spacer(),
                                    _buildPillAction(
                                      label:
                                          '${_playbackSpeed == _playbackSpeed.roundToDouble() ? _playbackSpeed.toInt() : _playbackSpeed}x',
                                      onTap: _cycleSpeed,
                                    ),
                                    const SizedBox(width: 10),
                                    _buildCircleControl(
                                      icon: _isMuted
                                          ? Icons.volume_off_rounded
                                          : Icons.volume_up_rounded,
                                      size: 34,
                                      iconSize: 18,
                                      onTap: _toggleMute,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                        )
                      else
                        const SizedBox(height: 24),
                    ],
                  ),
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildTopBar({bool alwaysVisible = false}) {
    return Container(
      height: 46,
      padding: const EdgeInsets.symmetric(horizontal: 12),
      color: alwaysVisible ? AppTheme.darkBackground : Colors.transparent,
      child: Row(
        children: [
          InkWell(
            borderRadius: BorderRadius.circular(20),
            onTap: widget.onBack,
            child: const Padding(
              padding: EdgeInsets.all(6),
              child: Icon(
                Icons.arrow_back_rounded,
                color: Colors.white,
                size: 22,
              ),
            ),
          ),
          const SizedBox(width: 8),
          Expanded(
            child: Text(
              widget.title,
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTheme.satoshi(
                fontSize: 15,
                fontWeight: FontWeight.bold,
                color: Colors.white,
              ),
            ),
          ),
          Container(
            padding: const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
            decoration: BoxDecoration(
              color: AppTheme.primary.withValues(alpha: 0.45),
              borderRadius: BorderRadius.circular(12),
              border: Border.all(
                color: AppTheme.secondary.withValues(alpha: 0.5),
              ),
            ),
            child: Text(
              'Video Pembahasan',
              style: AppTheme.inter(
                fontSize: 10,
                fontWeight: FontWeight.w600,
                color: AppTheme.secondaryLight,
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildPlayPauseButton(bool isPlaying) {
    return Material(
      color: AppTheme.primary.withValues(alpha: 0.92),
      shape: CircleBorder(
        side: BorderSide(
          color: AppTheme.secondary.withValues(alpha: 0.85),
          width: 1.5,
        ),
      ),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: _togglePlayPause,
        child: SizedBox(
          width: 64,
          height: 64,
          child: Icon(
            isPlaying ? Icons.pause_rounded : Icons.play_arrow_rounded,
            color: Colors.white,
            size: 36,
          ),
        ),
      ),
    );
  }

  Widget _buildCircleControl({
    required IconData icon,
    required double size,
    required double iconSize,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.black.withValues(alpha: 0.45),
      shape: const CircleBorder(),
      child: InkWell(
        customBorder: const CircleBorder(),
        onTap: onTap,
        child: SizedBox(
          width: size,
          height: size,
          child: Icon(icon, color: Colors.white, size: iconSize),
        ),
      ),
    );
  }

  Widget _buildPillAction({
    required String label,
    required VoidCallback onTap,
  }) {
    return Material(
      color: Colors.black.withValues(alpha: 0.45),
      borderRadius: BorderRadius.circular(16),
      child: InkWell(
        borderRadius: BorderRadius.circular(16),
        onTap: onTap,
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 6),
          child: Text(
            label,
            style: AppTheme.inter(
              fontSize: 12,
              fontWeight: FontWeight.bold,
              color: Colors.white,
            ),
          ),
        ),
      ),
    );
  }
}
