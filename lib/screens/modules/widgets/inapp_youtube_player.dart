import 'package:flutter/material.dart';
import 'package:flutter/services.dart';

import '../../../core/theme/app_theme.dart';
import '../../../core/utils/youtube_link.dart';
import 'inline_youtube_player.dart';
import 'native_drive_video_player.dart';

/// Halaman pemutar layar penuh (landscape) untuk video pembahasan motif batik.
/// Memutar video langsung di dalam aplikasi tanpa membuka aplikasi YouTube eksternal.
class InAppYoutubePlayerScreen extends StatefulWidget {
  final String videoId;
  final String title;

  const InAppYoutubePlayerScreen({
    super.key,
    required this.videoId,
    required this.title,
  });

  @override
  State<InAppYoutubePlayerScreen> createState() => _InAppYoutubePlayerScreenState();
}

class _InAppYoutubePlayerScreenState extends State<InAppYoutubePlayerScreen> {
  @override
  void initState() {
    super.initState();
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.immersiveSticky);
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.landscapeLeft,
      DeviceOrientation.landscapeRight,
    ]);
  }

  @override
  void dispose() {
    SystemChrome.setEnabledSystemUIMode(SystemUiMode.edgeToEdge);
    SystemChrome.setPreferredOrientations([
      DeviceOrientation.portraitUp,
      DeviceOrientation.portraitDown,
    ]);
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final isDrive = YoutubeLink.isGoogleDriveId(widget.videoId);

    return Scaffold(
      backgroundColor: Colors.black,
      body: isDrive
          ? NativeDriveVideoPlayer(
              fileId: widget.videoId,
              title: widget.title,
              onBack: () => Navigator.of(context).pop(),
            )
          : SafeArea(
              child: Column(
                children: [
                  Container(
                    height: 44,
                    padding: const EdgeInsets.symmetric(horizontal: 12),
                    color: AppTheme.darkBackground,
                    child: Row(
                      children: [
                        InkWell(
                          borderRadius: BorderRadius.circular(20),
                          onTap: () => Navigator.of(context).pop(),
                          child: const Padding(
                            padding: EdgeInsets.all(6),
                            child: Icon(
                              Icons.arrow_back_rounded,
                              color: Colors.white,
                              size: 20,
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
                              fontSize: 14,
                              fontWeight: FontWeight.bold,
                              color: Colors.white,
                            ),
                          ),
                        ),
                      ],
                    ),
                  ),
                  Expanded(
                    child: InlineYoutubePlayer(
                      videoId: widget.videoId,
                      title: widget.title,
                      fill: true,
                      autoplay: true,
                    ),
                  ),
                ],
              ),
            ),
    );
  }
}
