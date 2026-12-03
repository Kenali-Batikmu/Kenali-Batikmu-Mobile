import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:provider/provider.dart';

import '../../core/config/scan_thresholds_config.dart';
import '../../core/theme/app_theme.dart';
import '../../models/app_models.dart';
import '../../providers/app_provider.dart';
import '../../core/services/classifier_service.dart';
import '../../widgets/scan_result_sheet.dart';
import '../modules/module_detail_screen.dart';

export '../../widgets/scan_result_sheet.dart' show MotifSimilarityMatch;

/// Screen Universal Scan Batik
/// Mendukung pengoperasian di Windows Desktop (webcam / galeri fallback) maupun HP (Android / iOS)
class UniversalScanScreen extends StatefulWidget {
  final bool isActive;
  const UniversalScanScreen({super.key, this.isActive = true});

  @override
  State<UniversalScanScreen> createState() => _UniversalScanScreenState();
}

/// Alias backward-compatibility jika dipanggil dengan nama ScanScreen
typedef ScanScreen = UniversalScanScreen;

class _UniversalScanScreenState extends State<UniversalScanScreen>
    with WidgetsBindingObserver {
  CameraController? _cam;
  List<CameraDescription> _cams = [];
  int _camIdx = 0;
  File? _photo;
  Uint8List? _photoBytes;
  bool _flash = false;
  bool _grid = false;
  bool _busy = false;
  bool _isCamAvailable = true;
  String? _err;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    if (widget.isActive) {
      _initCam();
    }
  }

  @override
  void didUpdateWidget(UniversalScanScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (widget.isActive != oldWidget.isActive) {
      if (widget.isActive) {
        if (_cams.isEmpty) {
          _initCam();
        } else {
          _start();
        }
      } else {
        _stop();
      }
    }
  }

  Future<void> _stop() async {
    final old = _cam;
    _cam = null;
    if (mounted) setState(() {});
    await old?.dispose();
  }

  @override
  void dispose() {
    _cleanTemporaryPhoto();
    WidgetsBinding.instance.removeObserver(this);
    _cam?.dispose();
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      _stop();
    } else if (state == AppLifecycleState.resumed &&
        widget.isActive &&
        _cam == null &&
        _cams.isNotEmpty &&
        _isCamAvailable) {
      _start();
    }
  }

  /// Menampilkan foto yang sudah diambil/dipilih.
  /// Mendukung memory bytes (web & multiplatform aman), Image.network, atau Image.file.
  Widget _photoImage(
    File? file, {
    BoxFit fit = BoxFit.cover,
    double? width,
    double? height,
  }) {
    if (_photoBytes != null) {
      return Image.memory(_photoBytes!, fit: fit, width: width, height: height);
    }
    if (kIsWeb && file != null) {
      return Image.network(file.path, fit: fit, width: width, height: height);
    }
    if (file != null) {
      return Image.file(file, fit: fit, width: width, height: height);
    }
    return const SizedBox.shrink();
  }

  /// Inisialisasi kamera platform-aware (Windows & Mobile)
  Future<void> _initCam() async {
    try {
      _cams = await availableCameras();
      if (_cams.isEmpty) {
        if (mounted) {
          setState(() {
            _isCamAvailable = false;
            _err = 'Kamera perangkat tidak ditemukan. Gunakan tombol galeri untuk memilih foto batik.';
          });
        }
        return;
      }

      // Utamakan kamera belakang di HP, atau kamera pertama di Windows PC
      _camIdx = _cams.indexWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
      );
      if (_camIdx < 0) _camIdx = 0;

      await _start();
    } catch (e) {
      debugPrint('Info kamera: $e');
      if (mounted) {
        setState(() {
          _isCamAvailable = false;
          _err = 'Tidak dapat mengakses sensor kamera. Anda dapat memilih foto kain batik dari galeri.';
        });
      }
    }
  }

  Future<void> _start() async {
    if (!widget.isActive) return;
    if (_cams.isEmpty) return;
    final old = _cam;
    _cam = null;
    if (mounted) setState(() {});
    await old?.dispose();

    if (!widget.isActive) return;

    final c = CameraController(
      _cams[_camIdx],
      ResolutionPreset.high,
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.jpeg,
    );

    try {
      await c.initialize();
      _flash = false;
      if (!mounted || !widget.isActive) {
        await c.dispose();
        return;
      }
      setState(() {
        _cam = c;
        _isCamAvailable = true;
        _err = null;
      });
    } catch (e) {
      debugPrint('Gagal start kamera: $e');
      if (mounted) {
        setState(() {
          _isCamAvailable = false;
          _err = 'Kamera tidak dapat diinisialisasi. Gunakan mode pilih foto dari galeri.';
        });
      }
    }
  }

  void _snack(String m) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(m, style: AppTheme.inter(color: Colors.white, fontSize: 13)),
        backgroundColor: AppTheme.primary,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }

  Future<void> _toggleFlash() async {
    final c = _cam;
    if (c == null || !c.value.isInitialized) {
      _snack('Lampu kilat tidak tersedia.');
      return;
    }
    try {
      await c.setFlashMode(_flash ? FlashMode.off : FlashMode.torch);
      setState(() => _flash = !_flash);
    } catch (_) {
      _snack('Lampu kilat tidak didukung pada kamera ini.');
    }
  }

  Future<void> _switchCam() async {
    if (_cams.length < 2) {
      _snack('Hanya 1 kamera terdeteksi pada perangkat ini.');
      return;
    }
    _camIdx = (_camIdx + 1) % _cams.length;
    await _start();
  }

  Future<void> _shoot() async {
    final c = _cam;
    if (c != null && c.value.isInitialized && !c.value.isTakingPicture) {
      try {
        final x = await c.takePicture();
        final bytes = await x.readAsBytes();
        if (mounted) {
          setState(() {
            _photoBytes = bytes;
            if (!kIsWeb) _photo = File(x.path);
          });
        }
        return;
      } catch (e) {
        debugPrint('Gagal takePicture: $e');
      }
    }

    // Fallback ambil via ImagePicker jika kamera fisik tidak siap
    await _pick(source: ImageSource.camera);
  }

  Future<void> _pick({ImageSource source = ImageSource.gallery}) async {
    try {
      final x = await ImagePicker().pickImage(source: source);
      if (x != null && mounted) {
        final bytes = await x.readAsBytes();
        setState(() {
          _photoBytes = bytes;
          if (!kIsWeb) _photo = File(x.path);
        });
      }
    } catch (e) {
      _snack('Gagal memilih gambar: $e');
    }
  }

  Future<void> _send() async {
    if (_photo == null && _photoBytes == null && (_cam == null || !_cam!.value.isInitialized)) {
      // Jika belum ada foto & kamera tidak ada, langsung arahkan memilih dari galeri
      await _pick(source: ImageSource.gallery);
      if (_photo == null && _photoBytes == null) return;
    }

    // Jika pengguna menekan Kirim saat preview kamera aktif tanpa foto terpilih, otomatis ambil foto
    if (_photo == null && _photoBytes == null && _cam != null && _cam!.value.isInitialized) {
      await _shoot();
      if (_photo == null && _photoBytes == null) return;
    }

    if (_photo == null && _photoBytes == null) {
      _snack('Ambil foto atau pilih gambar dari galeri terlebih dahulu.');
      return;
    }

    if (!mounted) return;
    setState(() => _busy = true);

    try {
      if (!mounted) return;
      final provider = Provider.of<AppProvider>(context, listen: false);
      final motifs = List<BatikMotifModel>.from(provider.motifs);

      // 1. Jalankan inferensi embedding + cosine similarity On-Device TFLite
      final analysis = await BatikClassifierService.instance.analyzeTopK(
        _photoBytes ?? _photo!,
        k: 5,
        availableMotifs: motifs,
      );

      if (!mounted) return;
      if (analysis == null || analysis.matches.isEmpty) {
        setState(() => _busy = false);
        _snack('Model AI belum siap atau gagal menganalisis gambar.');
        return;
      }

      final top5Matches = buildMotifMatches(analysis.matches, motifs);

      // 2. Simpan ke riwayat provider hanya jika terindikasi memiliki karakter batik
      if (top5Matches.isNotEmpty &&
          analysis.category != ScanResultCategory.notBatik) {
        provider.addUniversalScanResult(
          motifName: top5Matches.first.motif.name,
          confidence: top5Matches.first.score,
        );
      }

      setState(() => _busy = false);

      // 3. Tampilkan Modal Sheet Hasil dengan 3 aturan kategori
      _showResultSheet(top5Matches, analysis.category);
    } catch (e) {
      if (mounted) setState(() => _busy = false);
      _snack('Gagal menganalisis gambar: $e');
    }
  }

  /// Menghapus file foto sementara dari disk cache HP saat sheet ditutup (Zero Storage Leak)
  void _cleanTemporaryPhoto() {
    _photoBytes = null;
    if (_photo != null) {
      final fileToDelete = _photo;
      try {
        if (!kIsWeb && fileToDelete != null && fileToDelete.existsSync()) {
          fileToDelete.deleteSync();
        }
      } catch (_) {}
      if (mounted) {
        setState(() => _photo = null);
      } else {
        _photo = null;
      }
    }
  }

  /// Membuka modul belajar dari motif terkait setelah sheet ditutup
  Future<void> _openModule(int motifId) async {
    final provider = Provider.of<AppProvider>(context, listen: false);
    if (provider.modules.isEmpty) return;
    final target = provider.modules.firstWhere(
      (m) => m.motifId == motifId,
      orElse: () => provider.modules.first,
    );
    await _stop();
    if (!mounted) return;
    await Navigator.push(
      context,
      MaterialPageRoute(builder: (_) => ModuleDetailScreen(module: target)),
    );
    if (mounted && widget.isActive) {
      _start();
    }
  }

  void _showResultSheet(
    List<MotifSimilarityMatch> matches,
    ScanResultCategory category,
  ) {
    if (matches.isEmpty) return;
    final top1 = matches.first;

    showScanResultBottomSheet(
      context: context,
      matches: matches,
      category: category,
      photoPreview: (_photo != null || _photoBytes != null)
          ? _photoImage(_photo)
          : const Icon(Icons.waves, color: AppTheme.accentGold, size: 28),
      onScanAgain: () {
        if (mounted) setState(() => _photo = null);
      },
      onOpenModule: () => _openModule(top1.motif.id),
    ).whenComplete(() {
      _cleanTemporaryPhoto();
    });
  }

  Widget _buildPreviewArea(bool isDark) {
    final c = _cam;

    if (_photo != null || _photoBytes != null) {
      return _photoImage(
        _photo,
        fit: BoxFit.cover,
        width: double.infinity,
        height: double.infinity,
      );
    }

    if (c != null && c.value.isInitialized && _isCamAvailable) {
      final size = c.value.previewSize;
      if (size != null) {
        return FittedBox(
          fit: BoxFit.cover,
          child: SizedBox(
            width: size.height,
            height: size.width,
            child: CameraPreview(c),
          ),
        );
      }
      return CameraPreview(c);
    }

    // Canvas / Mock Viewfinder fallback untuk Windows PC tanpa kamera fisik
    return Container(
      color: const Color(0xFF231C16),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Icon(
            Icons.waves,
            size: 160,
            color: Colors.white.withValues(alpha: 0.08),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(14),
                  decoration: BoxDecoration(
                    color: AppTheme.accentGold.withValues(alpha: 0.15),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(Icons.photo_camera_outlined, color: AppTheme.accentGold, size: 32),
                ),
                const SizedBox(height: 12),
                Text(
                  kIsWeb
                      ? 'Kamera Web'
                      : (Platform.isWindows ? 'Kamera Windows / Mode Galeri' : 'Mode Galeri'),
                  style: AppTheme.satoshi(fontSize: 15, fontWeight: FontWeight.bold, color: Colors.white),
                ),
                const SizedBox(height: 6),
                Text(
                  _err ?? 'Arahkan kamera ke kain batikmu atau klik tombol Galeri di bawah untuk mengunggah foto.',
                  textAlign: TextAlign.center,
                  style: AppTheme.inter(fontSize: 12, color: Colors.white70, height: 1.4),
                ),
                const SizedBox(height: 14),
                ElevatedButton.icon(
                  onPressed: () => _pick(source: ImageSource.gallery),
                  icon: const Icon(Icons.photo_library, size: 16),
                  label: const Text('Pilih dari Galeri'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 10),
                    shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(12)),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildGlassWidget(Widget child, {double radius = 20}) {
    return Container(
      decoration: BoxDecoration(
        color: Colors.black.withValues(alpha: 0.45),
        borderRadius: BorderRadius.circular(radius),
      ),
      child: child,
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    return Scaffold(
      backgroundColor: isDark ? AppTheme.darkBackground : AppTheme.background,
      body: SafeArea(
        child: Stack(
          children: [
            Column(
              children: [
                const SizedBox(height: 10),
                // Header Judul Sesuai PDF & Style Aplikasi
                Text(
                  'KENALI BATIKMU',
                  style: AppTheme.satoshi(
                    fontSize: 11,
                    fontWeight: FontWeight.w800,
                    color: AppTheme.primary,
                    letterSpacing: 1.2,
                  ),
                ),
                const SizedBox(height: 2),
                Text(
                  'Scan Batik Universal',
                  style: AppTheme.notoSerif(
                    fontSize: 20,
                    fontWeight: FontWeight.bold,
                    color: isDark ? Colors.white : AppTheme.textPrimary,
                  ),
                ),
                const SizedBox(height: 10),

                // Frame Viewfinder Utama Kamera
                Expanded(
                  child: Padding(
                    padding: const EdgeInsets.symmetric(horizontal: 16),
                    child: ClipRRect(
                      borderRadius: BorderRadius.circular(28),
                      child: Container(
                        color: Colors.black,
                        child: Stack(
                          fit: StackFit.expand,
                          children: [
                            _buildPreviewArea(isDark),
                            if (_grid) const CustomPaint(painter: _GridPainter()),
                            const CustomPaint(painter: _FramePainter()),

                            // Top Bar Overlays (Grid Toggle, Information Pill, Flash Toggle)
                            Positioned(
                              top: 14,
                              left: 12,
                              right: 12,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                children: [
                                  _buildGlassWidget(
                                    IconButton(
                                      icon: Icon(
                                        Icons.grid_on,
                                        size: 20,
                                        color: _grid ? AppTheme.accentGold : Colors.white,
                                      ),
                                      onPressed: () => setState(() => _grid = !_grid),
                                    ),
                                    radius: 18,
                                  ),
                                  Flexible(
                                    child: _buildGlassWidget(
                                      Padding(
                                        padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                                        child: Row(
                                          mainAxisSize: MainAxisSize.min,
                                          children: [
                                            const Icon(Icons.photo_camera_outlined, size: 14, color: AppTheme.accentGold),
                                            const SizedBox(width: 6),
                                            Flexible(
                                              child: Text(
                                                'Arahkan kamera ke kain batikmu',
                                                overflow: TextOverflow.ellipsis,
                                                style: AppTheme.inter(fontSize: 11.5, color: Colors.white),
                                              ),
                                            ),
                                          ],
                                        ),
                                      ),
                                    ),
                                  ),
                                  _buildGlassWidget(
                                    IconButton(
                                      icon: Icon(
                                        _flash ? Icons.flash_on : Icons.flash_off,
                                        size: 20,
                                        color: _flash ? AppTheme.accentGold : Colors.white,
                                      ),
                                      onPressed: _toggleFlash,
                                    ),
                                    radius: 18,
                                  ),
                                ],
                              ),
                            ),

                            // Bottom Bar Overlays (Galeri Thumbnail, Shutter Button, Switch Camera)
                            Positioned(
                              left: 16,
                              right: 16,
                              bottom: 16,
                              child: Row(
                                mainAxisAlignment: MainAxisAlignment.spaceBetween,
                                crossAxisAlignment: CrossAxisAlignment.center,
                                children: [
                                  // Tombol Galeri dengan Thumbnail
                                  GestureDetector(
                                    onTap: () => _pick(source: ImageSource.gallery),
                                    child: Stack(
                                      clipBehavior: Clip.none,
                                      children: [
                                        Container(
                                          width: 52,
                                          height: 52,
                                          decoration: BoxDecoration(
                                            borderRadius: BorderRadius.circular(14),
                                            border: Border.all(color: Colors.white, width: 2),
                                            color: Colors.black45,
                                          ),
                                          clipBehavior: Clip.antiAlias,
                                          child: (_photo == null && _photoBytes == null)
                                              ? const Icon(Icons.photo_library_outlined, color: Colors.white)
                                              : _photoImage(_photo),
                                        ),
                                        Positioned(
                                          right: -4,
                                          bottom: -4,
                                          child: Container(
                                            padding: const EdgeInsets.all(3),
                                            decoration: const BoxDecoration(
                                              color: Colors.black87,
                                              shape: BoxShape.circle,
                                            ),
                                            child: const Icon(Icons.image_outlined, size: 12, color: Colors.white),
                                          ),
                                        ),
                                      ],
                                    ),
                                  ),

                                  // Shutter Button
                                  GestureDetector(
                                    onTap: _shoot,
                                    child: Container(
                                      width: 76,
                                      height: 76,
                                      padding: const EdgeInsets.all(5),
                                      decoration: BoxDecoration(
                                        shape: BoxShape.circle,
                                        border: Border.all(color: Colors.white, width: 4),
                                      ),
                                      child: Container(
                                        decoration: const BoxDecoration(
                                          shape: BoxShape.circle,
                                          color: AppTheme.primary,
                                        ),
                                        child: const Icon(Icons.camera, color: Colors.white, size: 30),
                                      ),
                                    ),
                                  ),

                                  // Tombol Switch Kamera (Depan / Belakang / Perangkat Lain)
                                  _buildGlassWidget(
                                    IconButton(
                                      icon: const Icon(Icons.flip_camera_android_outlined, color: Colors.white),
                                      onPressed: _switchCam,
                                    ),
                                    radius: 16,
                                  ),
                                ],
                              ),
                            ),
                          ],
                        ),
                      ),
                    ),
                  ),
                ),

                // Tombol Kirim untuk Dinilai Sesuai PDF Page 10 & Design App
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 14, 16, 4),
                  child: SizedBox(
                    width: double.infinity,
                    height: 52,
                    child: ElevatedButton.icon(
                      onPressed: _busy ? null : _send,
                      style: ElevatedButton.styleFrom(
                        backgroundColor: const Color(0xFF5A3416),
                        foregroundColor: Colors.white,
                        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(16)),
                      ),
                      icon: const Icon(Icons.auto_awesome, size: 18, color: AppTheme.accentGold),
                      label: Text(
                        'Kirim untuk Dinilai',
                        style: AppTheme.satoshi(fontSize: 15, color: Colors.white, fontWeight: FontWeight.bold),
                      ),
                    ),
                  ),
                ),

                TextButton(
                  onPressed: () => Navigator.maybePop(context),
                  child: Text(
                    'Kembali ke Beranda',
                    style: AppTheme.inter(
                      fontSize: 12.5,
                      color: isDark ? Colors.white70 : AppTheme.primary,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
              ],
            ),

            // Loading Overlay saat Menganalisis
            if (_busy)
              Positioned.fill(
                child: Container(
                  color: Colors.black.withValues(alpha: 0.7),
                  alignment: Alignment.center,
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      const CircularProgressIndicator(color: AppTheme.accentGold),
                      const SizedBox(height: 16),
                      Text(
                        'Menganalisis motif batik...',
                        style: AppTheme.satoshi(fontSize: 14, color: Colors.white, fontWeight: FontWeight.w600),
                      ),
                    ],
                  ),
                ),
              ),
          ],
        ),
      ),
    );
  }
}

/// Canvas Painter bingkai sudut kuning emas viewfinder
class _FramePainter extends CustomPainter {
  const _FramePainter();

  @override
  void paint(Canvas canvas, Size size) {
    final w = size.width * 0.64;
    final h = w * 0.80;
    final r = Rect.fromCenter(
      center: Offset(size.width / 2, size.height * 0.45),
      width: w,
      height: h,
    );

    final p = Paint()
      ..color = AppTheme.accentGold
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;

    const l = 26.0;

    // Kiri-Atas
    canvas.drawLine(r.topLeft, r.topLeft + const Offset(l, 0), p);
    canvas.drawLine(r.topLeft, r.topLeft + const Offset(0, l), p);
    // Kanan-Atas
    canvas.drawLine(r.topRight, r.topRight + const Offset(-l, 0), p);
    canvas.drawLine(r.topRight, r.topRight + const Offset(0, l), p);
    // Kiri-Bawah
    canvas.drawLine(r.bottomLeft, r.bottomLeft + const Offset(l, 0), p);
    canvas.drawLine(r.bottomLeft, r.bottomLeft + const Offset(0, -l), p);
    canvas.drawLine(r.bottomRight, r.bottomRight + const Offset(-l, 0), p);
    canvas.drawLine(r.bottomRight, r.bottomRight + const Offset(0, -l), p);
  }

  @override
  bool shouldRepaint(covariant CustomPainter old) => false;
}

/// Canvas Painter garis bantu grid 3x3
class _GridPainter extends CustomPainter {
  const _GridPainter();

  @override
  void paint(Canvas canvas, Size size) {
    final p = Paint()
      ..color = Colors.white24
      ..strokeWidth = 1;

    for (var i = 1; i < 3; i++) {
      canvas.drawLine(Offset(size.width * i / 3, 0), Offset(size.width * i / 3, size.height), p);
      canvas.drawLine(Offset(0, size.height * i / 3), Offset(size.width, size.height * i / 3), p);
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter old) => false;
}