import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:image_picker/image_picker.dart';
import 'package:path_provider/path_provider.dart';
import 'package:provider/provider.dart';

import '../../core/config/scan_thresholds_config.dart';
import '../../core/theme/app_theme.dart';
import '../../core/utils/webp_converter.dart';
import '../../models/app_models.dart';
import '../../providers/app_provider.dart';
import '../../providers/quiz_provider.dart';
import '../../core/services/classifier_service.dart';
import '../../widgets/scan_result_sheet.dart';

class PracticeQuizScreen extends StatefulWidget {
  final ModuleModel module;
  final bool initialShowResult;
  final ScanHistoryModel? historyData;
  final VoidCallback? onClickSound;
  final void Function(bool passed)? onResultEffect;
  final VoidCallback? onNavigationEffect;

  const PracticeQuizScreen({
    super.key,
    required this.module,
    this.initialShowResult = false,
    this.historyData,
    this.onClickSound,
    this.onResultEffect,
    this.onNavigationEffect,
  });

  @override
  State<PracticeQuizScreen> createState() => _PracticeQuizScreenState();
}

class _PracticeQuizScreenState extends State<PracticeQuizScreen>
    with WidgetsBindingObserver {
  CameraController? _cam;
  List<CameraDescription> _cams = [];
  int _camIdx = 0;
  File? _photo;
  Uint8List? _photoBytes;
  bool _flash = false;
  bool _grid = false;
  bool _isCamAvailable = true;
  bool _isAnalyzing = false;
  bool _hasResult = false;
  bool _resultEffectTriggered = false;
  bool _isReturningHome = false;
  bool _isNavigatingAway = false;
  bool _isSubmittingAssessment = false;
  String? _camErr;

  // Hasil evaluasi inferensi TFLite On-Device
  double _evaluatedScore = 0.0;
  bool _evaluatedPassed = false;
  String _evaluatedMotifName = '';
  ScanResultCategory _evaluatedCategory = ScanResultCategory.batikInDataset;
  List<MotifSimilarityMatch> _evaluatedMatches = [];
  bool _evaluatedTargetMatched = true;
  String? _evaluatedFeedback;
  String? _historyImagePath;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);

    if (widget.initialShowResult) {
      _hasResult = true;
      final hist = widget.historyData;
      if (hist != null) {
        _evaluatedScore = hist.score;
        _evaluatedPassed = hist.passed;
        _evaluatedMotifName =
            hist.motifName ?? widget.module.title.replaceAll('\n', ' ');
        _historyImagePath = hist.imagePath;
      } else {
        final double score = widget.module.practiceScore != null
            ? (widget.module.practiceScore! > 1.0
                  ? widget.module.practiceScore! / 100.0
                  : widget.module.practiceScore!.toDouble())
            : 0.0;
        _evaluatedScore = score;
        _evaluatedPassed = widget.module.practiceDone;
        _evaluatedMotifName = widget.module.title.replaceAll('\n', ' ');
      }
      final threshold = widget.module.passingScore > 0
          ? widget.module.passingScore / 100.0
          : 0.70;
      _evaluatedCategory =
          ScanThresholdsConfig.categorizeFromMappedScore(_evaluatedScore);
      _evaluatedTargetMatched = _evaluatedPassed ||
          (_evaluatedCategory == ScanResultCategory.batikInDataset &&
              _evaluatedScore < threshold);
      if (!_evaluatedTargetMatched &&
          _evaluatedCategory == ScanResultCategory.batikInDataset) {
        _evaluatedFeedback = ScanThresholdsConfig.messagePracticeWrongTarget;
      }
      _evaluatedMatches = [
        MotifSimilarityMatch(
          motif: BatikMotifModel(
            id: widget.module.motifId,
            name: _evaluatedMotifName,
            slug: _evaluatedMotifName.toLowerCase().replaceAll(' ', '_'),
            originRegion: 'Nusantara',
            shortDescription: widget.module.description,
            mlClassIndex: 0,
          ),
          score: _evaluatedScore,
        ),
      ];

      // Jika riwayat path foto kosong, cek apakah file lokal tersimpan di direktori aplikasi
      if ((_historyImagePath == null || _historyImagePath!.isEmpty) &&
          !kIsWeb) {
        getApplicationDocumentsDirectory()
            .then((docsDir) {
              final prefix = 'practice_mod_${widget.module.id}';
              final matches = docsDir
                  .listSync()
                  .whereType<File>()
                  .where((f) {
                    final name = f.uri.pathSegments.isNotEmpty
                        ? f.uri.pathSegments.last
                        : '';
                    return name == '$prefix.webp' ||
                        name == '$prefix.jpg' ||
                        name.startsWith('${prefix}_');
                  })
                  .toList();
              if (matches.isNotEmpty && mounted) {
                matches.sort(
                  (a, b) => b.lastModifiedSync().compareTo(a.lastModifiedSync()),
                );
                setState(() {
                  _historyImagePath = matches.first.path;
                });
              }
            })
            .catchError((_) {});
      }
      _playResultEffectOnce();
    }

    _initCam();
  }

  @override
  void dispose() {
    _cleanTemporaryPhoto();
    WidgetsBinding.instance.removeObserver(this);
    _cam?.dispose();
    super.dispose();
  }

  /// Menghapus file foto sementara dari disk cache (Zero Storage Leak)
  /// File permanen 'practice_mod_{moduleId}.jpg' TIDAK dihapus agar riwayat tetap terbaca
  void _cleanTemporaryPhoto() {
    _photoBytes = null;
    if (_photo != null) {
      final f = _photo;
      try {
        if (!kIsWeb && f != null && f.existsSync()) {
          final isPermanent = f.path.contains('practice_mod_');
          if (!isPermanent) {
            f.deleteSync();
          }
        }
      } catch (_) {}
      if (mounted) {
        setState(() => _photo = null);
      } else {
        _photo = null;
      }
    }
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive ||
        state == AppLifecycleState.paused) {
      final c = _cam;
      _cam = null;
      if (mounted) setState(() {});
      c?.dispose();
    } else if (state == AppLifecycleState.resumed &&
        _cam == null &&
        _cams.isNotEmpty &&
        _isCamAvailable) {
      _startCam();
    }
  }

  /// Inisialisasi kamera platform-aware (Windows & HP)
  Future<void> _initCam() async {
    try {
      _cams = await availableCameras();
      if (_cams.isEmpty) {
        if (mounted) {
          setState(() {
            _isCamAvailable = false;
            _camErr = 'Kamera tidak ditemukan. Anda dapat mengunggah foto kain batik dari galeri.';
          });
        }
        return;
      }

      // Pilih kamera belakang pada HP, atau kamera pertama pada Windows PC
      _camIdx = _cams.indexWhere(
        (c) => c.lensDirection == CameraLensDirection.back,
      );
      if (_camIdx < 0) _camIdx = 0;

      await _startCam();
    } catch (e) {
      debugPrint('Info kamera praktikum: $e');
      if (mounted) {
        setState(() {
          _isCamAvailable = false;
          _camErr = 'Sensor kamera tidak tersedia. Silakan gunakan fitur unggah foto dari galeri.';
        });
      }
    }
  }

  Future<void> _startCam() async {
    if (_cams.isEmpty) return;
    final old = _cam;
    _cam = null;
    if (mounted) setState(() {});
    await old?.dispose();

    final c = CameraController(
      _cams[_camIdx],
      ResolutionPreset.high,
      enableAudio: false,
      imageFormatGroup: ImageFormatGroup.jpeg,
    );

    try {
      await c.initialize();
      _flash = false;
      if (!mounted) {
        await c.dispose();
        return;
      }
      setState(() {
        _cam = c;
        _isCamAvailable = true;
        _camErr = null;
      });
    } catch (e) {
      debugPrint('Gagal inisialisasi kamera praktikum: $e');
      if (mounted) {
        setState(() {
          _isCamAvailable = false;
          _camErr = 'Gagal mengakses kamera. Silakan pilih foto kain batik dari galeri.';
        });
      }
    }
  }

  void _snack(String msg) {
    if (!mounted) return;
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          msg,
          style: AppTheme.inter(color: Colors.white, fontSize: 13),
        ),
        backgroundColor: AppTheme.primary,
        behavior: SnackBarBehavior.floating,
        shape: RoundedRectangleBorder(borderRadius: BorderRadius.circular(10)),
      ),
    );
  }

  void _playPracticeClick() {
    try {
      widget.onClickSound?.call();
    } catch (error, stackTrace) {
      debugPrint('Gagal memulai efek klik praktikum: $error\n$stackTrace');
    }
  }

  void _playResultEffectOnce() {
    if (_resultEffectTriggered) return;
    _resultEffectTriggered = true;
    _requestResultEffect(afterFrame: true);
  }

  void _requestResultEffect({required bool afterFrame}) {
    void play() {
      if (!mounted) return;
      try {
        widget.onResultEffect?.call(_evaluatedPassed);
      } catch (error, stackTrace) {
        debugPrint('Gagal memulai efek hasil praktikum: $error\n$stackTrace');
      }
    }

    if (afterFrame) {
      WidgetsBinding.instance.addPostFrameCallback((_) => play());
    } else {
      play();
    }
  }

  void _handlePracticeBack() {
    if (_isNavigatingAway) return;
    _isNavigatingAway = true;
    _playPracticeClick();
    Navigator.pop(context);
  }

  void _handleResultBack() {
    if (_isNavigatingAway) return;
    _playPracticeClick();
    if (widget.initialShowResult && Navigator.canPop(context)) {
      _isNavigatingAway = true;
      Navigator.pop(context);
    } else {
      setState(() {
        _resultEffectTriggered = false;
        _hasResult = false;
      });
    }
  }

  void _returnToHome() {
    if (_isReturningHome) return;
    _isReturningHome = true;
    _isNavigatingAway = true;
    _playPracticeClick();
    try {
      widget.onNavigationEffect?.call();
    } catch (error, stackTrace) {
      debugPrint('Gagal memulai efek navigasi praktikum: $error\n$stackTrace');
    }
    _cleanTemporaryPhoto();
    Navigator.popUntil(context, (route) => route.isFirst);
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
    await _startCam();
  }

  Future<void> _shootPhoto() async {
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
        debugPrint('Error takePicture praktikum: $e');
      }
    }

    // Jika kamera tidak aktif, arahkan ke picker galeri
    await _pickFromGallery();
  }

  Future<void> _pickFromGallery() async {
    try {
      final x = await ImagePicker().pickImage(source: ImageSource.gallery);
      if (x != null && mounted) {
        final bytes = await x.readAsBytes();
        setState(() {
          _photoBytes = bytes;
          if (!kIsWeb) _photo = File(x.path);
        });
      }
    } catch (e) {
      _snack('Gagal memilih gambar dari galeri: $e');
    }
  }

  Future<void> _submitAssessment() async {
    if (_isSubmittingAssessment) return;
    _isSubmittingAssessment = true;
    _playPracticeClick();

    try {
      // Jika belum ada foto & kamera aktif, ambil foto otomatis
      if (_photo == null &&
          _photoBytes == null &&
          _cam != null &&
          _cam!.value.isInitialized) {
        await _shootPhoto();
      }

      // Jika kamera tidak ada & foto belum dipilih, minta pilih dari galeri
      if (_photo == null &&
          _photoBytes == null &&
          (_cam == null || !_cam!.value.isInitialized)) {
        await _pickFromGallery();
      }

      if (_photo == null && _photoBytes == null) {
        _snack(
          'Ambil foto karyamu atau unggah gambar dari galeri terlebih dahulu.',
        );
        return;
      }

      if (!mounted) return;
      setState(() => _isAnalyzing = true);

      try {
        if (!mounted) return;
        final provider = Provider.of<AppProvider>(context, listen: false);
        final motifs = provider.motifs;

        // Ambil motif target dari modul
        final targetMotif = motifs.firstWhere(
          (m) => m.id == widget.module.motifId,
          orElse: () => motifs.isNotEmpty
              ? motifs.first
              : BatikMotifModel(
                  id: widget.module.motifId,
                  name: widget.module.title,
                  slug: widget.module.title.toLowerCase().replaceAll(' ', '_'),
                  originRegion: 'Nusantara',
                  shortDescription: '',
                  mlClassIndex: 0,
                ),
        );

        // Jalankan klasifikasi berbasis embedding + cosine similarity (sama dengan Scan Foto)
        final analysis = await BatikClassifierService.instance.analyzeForModule(
          _photoBytes ?? _photo!,
          targetMotifId: widget.module.motifId,
          targetMotifSlug: targetMotif.slug,
          targetModuleTitle: widget.module.title,
          passingScore: widget.module.passingScore,
          availableMotifs: motifs,
        );

        if (!mounted) return;
        if (analysis == null || analysis.top1 == null) {
          setState(() => _isAnalyzing = false);
          _snack('Model AI belum siap atau gagal menganalisis gambar.');
          return;
        }

        final top1 = analysis.top1!;
        final fitScore =
            analysis.targetConfidence ??
            (analysis.isTargetMatched ? top1.confidence : 0.0);
        final passed = analysis.isPracticePassed;
        final motifName = top1.motifName;
        final matches = buildMotifMatches(analysis.matches, motifs);

        final int intFitScore =
            (fitScore > 1.0 ? fitScore : fitScore * 100).round().clamp(0, 100);
        final currentModule = provider.modules
            .where((m) => m.id == widget.module.id)
            .firstOrNull;
        final existingAttempt = provider.scanHistories
            .where((s) => s.moduleId == widget.module.id && s.scanType == 'kuismu')
            .firstOrNull;
        final bool shouldSaveResult = QuizProvider.shouldReplacePracticeResultForState(
          newScore: intFitScore,
          newPassed: passed,
          module: currentModule,
          existingAttempt: existingAttempt,
          passingScore: widget.module.passingScore,
        );

        String? savedPermanentPath;
        if (shouldSaveResult && !kIsWeb) {
          try {
            final docsDir = await getApplicationDocumentsDirectory();
            final prefix = 'practice_mod_${widget.module.id}';
            // Hapus file foto praktikum lama milik modul ini & bersihkan cache FileImage lama
            for (final entity in docsDir.listSync()) {
              if (entity is File) {
                final name = entity.uri.pathSegments.isNotEmpty
                    ? entity.uri.pathSegments.last
                    : '';
                if (name == '$prefix.webp' ||
                    name == '$prefix.jpg' ||
                    name.startsWith('${prefix}_')) {
                  PaintingBinding.instance.imageCache.evict(FileImage(entity));
                  try {
                    entity.deleteSync();
                  } catch (_) {}
                }
              }
            }
            // Konversi foto ke WebP sebelum disimpan ke lokal & dikirim ke server/storage
            final Uint8List? rawBytes =
                _photoBytes ??
                (_photo != null && _photo!.existsSync()
                    ? await _photo!.readAsBytes()
                    : null);
            if (rawBytes != null && rawBytes.isNotEmpty) {
              final converted = await WebpConverter.convertToWebp(rawBytes);
              // Gunakan nama unik bertimestamp agar Flutter ImageCache selalu memuat foto terbaru
              final permanentFile = File(
                '${docsDir.path}/${prefix}_${DateTime.now().millisecondsSinceEpoch}.${converted.extension}',
              );
              await permanentFile.writeAsBytes(converted.bytes, flush: true);
              savedPermanentPath = permanentFile.path;
              _historyImagePath = permanentFile.path;
              _photo = permanentFile;
              _photoBytes = converted.bytes;
            }
          } catch (e) {
            debugPrint('Gagal menyimpan file permanen praktikum: $e');
          }
        }

        if (!mounted) return;

        if (shouldSaveResult) {
          provider.savePracticeResult(
            widget.module.id,
            fitScore,
            passed,
            imagePath: savedPermanentPath ?? _photo?.path,
          );
        }

        setState(() {
          _isAnalyzing = false;
          _evaluatedScore = fitScore;
          _evaluatedPassed = passed;
          _evaluatedMotifName = motifName;
          _evaluatedCategory = analysis.category;
          _evaluatedMatches = matches;
          _evaluatedTargetMatched = analysis.isTargetMatched;
          _evaluatedFeedback = analysis.practiceFeedback;
        });
        _playResultEffectOnce();

        // Tampilkan bottom sheet yang sama seperti Scan Foto di Beranda
        showScanResultBottomSheet(
          context: context,
          matches: matches,
          category: analysis.category,
          photoPreview: _buildPracticePhotoThumbnail(),
          isPracticeMode: true,
          targetModuleTitle: widget.module.title.replaceAll('\n', ' '),
          isTargetMatched: analysis.isTargetMatched,
          isPracticePassed: passed,
          practiceFeedback: analysis.practiceFeedback,
          onScanAgain: () {
            _playPracticeClick();
            _cleanTemporaryPhoto();
            if (mounted) {
              setState(() {
                _resultEffectTriggered = false;
                _photo = null;
                _photoBytes = null;
              });
            }
          },
          onBackToHome: _returnToHome,
        ).whenComplete(() {
          if (mounted) {
            _resultEffectTriggered = false;
            _cleanTemporaryPhoto();
          }
        });
      } catch (e) {
        if (mounted) setState(() => _isAnalyzing = false);
        _snack('Gagal menilai hasil praktikum: $e');
      }
    } finally {
      _isSubmittingAssessment = false;
    }
  }

  Widget _buildViewfinderContent(bool isDark) {
    if (_photo != null || _photoBytes != null) {
      return Stack(
        fit: StackFit.expand,
        children: [
          if (_photoBytes != null)
            Image.memory(_photoBytes!, fit: BoxFit.cover)
          else if (kIsWeb && _photo != null)
            Image.network(_photo!.path, fit: BoxFit.cover)
          else if (_photo != null)
            Image.file(_photo!, fit: BoxFit.cover),
          Positioned(
            top: 12,
            right: 12,
            child: GestureDetector(
              onTap: () => setState(() {
                _photo = null;
                _photoBytes = null;
              }),
              child: Container(
                padding: const EdgeInsets.symmetric(
                  horizontal: 10,
                  vertical: 6,
                ),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.65),
                  borderRadius: BorderRadius.circular(16),
                ),
                child: const Row(
                  children: [
                    Icon(Icons.refresh, color: Colors.white, size: 14),
                    SizedBox(width: 4),
                    Text(
                      'Foto Ulang',
                      style: TextStyle(
                        color: Colors.white,
                        fontSize: 11,
                        fontWeight: FontWeight.bold,
                      ),
                    ),
                  ],
                ),
              ),
            ),
          ),
        ],
      );
    }

    final c = _cam;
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

    // Fallback Viewfinder Canvas ketika Kamera tidak tersedia / di Windows tanpa Webcam
    return Container(
      color: const Color(0xFF2B231D),
      child: Stack(
        alignment: Alignment.center,
        children: [
          Positioned.fill(
            child: Center(
              child: Icon(
                Icons.waves,
                size: 160,
                color: Colors.white.withValues(alpha: 0.1),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 24),
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Container(
                  padding: const EdgeInsets.all(12),
                  decoration: BoxDecoration(
                    color: AppTheme.accentGold.withValues(alpha: 0.2),
                    shape: BoxShape.circle,
                  ),
                  child: const Icon(
                    Icons.cloud_upload_outlined,
                    color: AppTheme.accentGold,
                    size: 30,
                  ),
                ),
                const SizedBox(height: 12),
                Text(
                  kIsWeb
                      ? 'Unggah Foto Hasil Praktikum'
                      : (Platform.isWindows
                            ? 'Kamera Windows / Mode Upload Gambar'
                            : 'Unggah Foto Praktikum'),
                  style: AppTheme.satoshi(
                    fontSize: 15,
                    fontWeight: FontWeight.bold,
                    color: Colors.white,
                  ),
                ),
                const SizedBox(height: 6),
                Text(
                  _camErr ?? 'Arahkan kamera ke kain batikmu atau unggah gambar dari galeri perangkat.',
                  textAlign: TextAlign.center,
                  style: AppTheme.inter(
                    fontSize: 12,
                    color: Colors.white70,
                    height: 1.4,
                  ),
                ),
                const SizedBox(height: 14),
                ElevatedButton.icon(
                  onPressed: _pickFromGallery,
                  icon: const Icon(Icons.photo_library, size: 16),
                  label: const Text('Unggah Gambar dari Galeri'),
                  style: ElevatedButton.styleFrom(
                    backgroundColor: AppTheme.primary,
                    foregroundColor: Colors.white,
                    padding: const EdgeInsets.symmetric(
                      horizontal: 16,
                      vertical: 10,
                    ),
                    shape: RoundedRectangleBorder(
                      borderRadius: BorderRadius.circular(12),
                    ),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;

    if (_hasResult) {
      return _buildHasilPenilaianView(context, isDark);
    }

    return Scaffold(
      backgroundColor: isDark ? AppTheme.darkBackground : AppTheme.background,
      appBar: AppBar(
        backgroundColor: isDark ? AppTheme.darkSurface : Colors.white,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          color: isDark ? Colors.white : AppTheme.textPrimary,
          onPressed: _handlePracticeBack,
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
              '${widget.module.headerTitle} - Kuis Praktikum',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTheme.satoshi(
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        centerTitle: true,
      ),
      body: SafeArea(
        child: SingleChildScrollView(
          padding: const EdgeInsets.symmetric(horizontal: 20, vertical: 12),
          child: Column(
            children: [
              // Frame Viewfinder Utama Kamera / Upload
              Container(
                height: 480,
                width: double.infinity,
                decoration: BoxDecoration(
                  color: const Color(0xFF2B231D),
                  borderRadius: BorderRadius.circular(28),
                  border: Border.all(
                    color: isDark ? AppTheme.darkBorder : AppTheme.border,
                  ),
                ),
                child: ClipRRect(
                  borderRadius: BorderRadius.circular(27),
                  child: Stack(
                    fit: StackFit.expand,
                    children: [
                      _buildViewfinderContent(isDark),

                      // Grid Overlay jika diaktifkan
                      if (_grid && _photo == null)
                        const CustomPaint(painter: _GridPainter()),

                      // Top Bar Kamera (Grid Toggle, Pill Instruksi, Flash Toggle)
                      Positioned(
                        top: 14,
                        left: 14,
                        right: 14,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceBetween,
                          children: [
                            GestureDetector(
                              onTap: () => setState(() => _grid = !_grid),
                              child: Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.45),
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  Icons.grid_on,
                                  color: _grid
                                      ? AppTheme.accentGold
                                      : Colors.white,
                                  size: 18,
                                ),
                              ),
                            ),
                            Container(
                              padding: const EdgeInsets.symmetric(
                                horizontal: 14,
                                vertical: 6,
                              ),
                              decoration: BoxDecoration(
                                color: Colors.black.withValues(alpha: 0.55),
                                borderRadius: BorderRadius.circular(20),
                              ),
                              child: Row(
                                children: [
                                  const Icon(
                                    Icons.camera_alt,
                                    color: AppTheme.accentGold,
                                    size: 14,
                                  ),
                                  const SizedBox(width: 6),
                                  Text(
                                    _photo != null
                                        ? 'Foto Karyamu Terpilih'
                                        : 'Arahkan kamera ke kain batikmu',
                                    style: const TextStyle(
                                      color: Colors.white,
                                      fontSize: 11,
                                    ),
                                  ),
                                ],
                              ),
                            ),
                            GestureDetector(
                              onTap: _toggleFlash,
                              child: Container(
                                padding: const EdgeInsets.all(8),
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.45),
                                  shape: BoxShape.circle,
                                ),
                                child: Icon(
                                  _flash ? Icons.flash_on : Icons.flash_off,
                                  color: _flash
                                      ? AppTheme.accentGold
                                      : Colors.white,
                                  size: 18,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),

                      // Focus Reticle Frame (jika foto belum diambil)
                      if (_photo == null)
                        Center(
                          child: Container(
                            width: 220,
                            height: 220,
                            decoration: BoxDecoration(
                              border: Border.all(
                                color: AppTheme.accentGold,
                                width: 2,
                              ),
                              borderRadius: BorderRadius.circular(16),
                            ),
                            child: Stack(
                              children: [
                                Positioned(
                                  top: 60,
                                  left: 60,
                                  child: Container(
                                    width: 10,
                                    height: 10,
                                    decoration: const BoxDecoration(
                                      color: AppTheme.accentGold,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ),
                                Positioned(
                                  top: 100,
                                  right: 60,
                                  child: Container(
                                    width: 10,
                                    height: 10,
                                    decoration: const BoxDecoration(
                                      color: AppTheme.accentGold,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ),
                                Positioned(
                                  bottom: 60,
                                  left: 80,
                                  child: Container(
                                    width: 10,
                                    height: 10,
                                    decoration: const BoxDecoration(
                                      color: AppTheme.accentGold,
                                      shape: BoxShape.circle,
                                    ),
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),

                      // Bottom Controls (Galeri Upload, Shutter Capture, Switch Cam)
                      Positioned(
                        bottom: 20,
                        left: 20,
                        right: 20,
                        child: Row(
                          mainAxisAlignment: MainAxisAlignment.spaceAround,
                          children: [
                            // Tombol Galeri Upload Gambar
                            GestureDetector(
                              onTap: _pickFromGallery,
                              child: Container(
                                width: 46,
                                height: 46,
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.5),
                                  borderRadius: BorderRadius.circular(14),
                                  border: Border.all(color: Colors.white70),
                                ),
                                child: const Icon(
                                  Icons.photo_library,
                                  color: Colors.white,
                                  size: 22,
                                ),
                              ),
                            ),

                            // Tombol Shutter Ambil Foto
                            GestureDetector(
                              onTap: _isAnalyzing ? null : _shootPhoto,
                              child: Container(
                                width: 72,
                                height: 72,
                                decoration: BoxDecoration(
                                  shape: BoxShape.circle,
                                  border: Border.all(
                                    color: Colors.white,
                                    width: 4,
                                  ),
                                ),
                                child: Center(
                                  child: Container(
                                    width: 56,
                                    height: 56,
                                    decoration: const BoxDecoration(
                                      color: AppTheme.primary,
                                      shape: BoxShape.circle,
                                    ),
                                    child: const Icon(
                                      Icons.camera,
                                      color: Colors.white,
                                      size: 28,
                                    ),
                                  ),
                                ),
                              ),
                            ),

                            // Tombol Flip Switch Camera
                            GestureDetector(
                              onTap: _switchCam,
                              child: Container(
                                width: 46,
                                height: 46,
                                decoration: BoxDecoration(
                                  color: Colors.black.withValues(alpha: 0.5),
                                  shape: BoxShape.circle,
                                ),
                                child: const Icon(
                                  Icons.flip_camera_ios,
                                  color: Colors.white,
                                  size: 22,
                                ),
                              ),
                            ),
                          ],
                        ),
                      ),

                      // Overlay Loading saat Penilaian
                      if (_isAnalyzing)
                        Container(
                          color: Colors.black.withValues(alpha: 0.7),
                          child: const Center(
                            child: Column(
                              mainAxisSize: MainAxisSize.min,
                              children: [
                                CircularProgressIndicator(
                                  color: AppTheme.accentGold,
                                ),
                                SizedBox(height: 14),
                                Text(
                                  'Menganalisis & Menilai Karyamu...',
                                  style: TextStyle(
                                    color: Colors.white,
                                    fontSize: 13,
                                    fontWeight: FontWeight.bold,
                                  ),
                                ),
                              ],
                            ),
                          ),
                        ),
                    ],
                  ),
                ),
              ),
              const SizedBox(height: 18),

              // Tombol Kirim untuk Dinilai
              ElevatedButton(
                onPressed: _isAnalyzing ? null : _submitAssessment,
                style: ElevatedButton.styleFrom(
                  backgroundColor: const Color(0xFF5A3416),
                  foregroundColor: Colors.white,
                  minimumSize: const Size.fromHeight(50),
                  shape: RoundedRectangleBorder(
                    borderRadius: BorderRadius.circular(14),
                  ),
                ),
                child: _isAnalyzing
                    ? const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          SizedBox(
                            width: 18,
                            height: 18,
                            child: CircularProgressIndicator(
                              color: Colors.white,
                              strokeWidth: 2,
                            ),
                          ),
                          SizedBox(width: 10),
                          Text('Menilai...'),
                        ],
                      )
                    : const Row(
                        mainAxisAlignment: MainAxisAlignment.center,
                        children: [
                          Icon(
                            Icons.auto_awesome,
                            size: 16,
                            color: AppTheme.accentGold,
                          ),
                          SizedBox(width: 8),
                          Text('Kirim untuk Dinilai'),
                        ],
                      ),
              ),
              const SizedBox(height: 12),

              GestureDetector(
                onTap: _handlePracticeBack,
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 8),
                  child: Text(
                    'Kembali ke Halaman Kuis',
                    style: AppTheme.inter(
                      fontSize: 13,
                      fontWeight: FontWeight.w600,
                      color: AppTheme.textSecondary,
                    ),
                  ),
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  Widget _buildPracticePhotoThumbnail() {
    Widget? imageWidget;

    if (_photoBytes != null) {
      imageWidget = Image.memory(_photoBytes!, fit: BoxFit.cover);
    } else if (_photo != null) {
      if (kIsWeb) {
        imageWidget = Image.network(_photo!.path, fit: BoxFit.cover);
      } else if (_photo!.existsSync()) {
        imageWidget = Image.file(_photo!, fit: BoxFit.cover);
      }
    } else if (_historyImagePath != null && _historyImagePath!.isNotEmpty) {
      if (_historyImagePath!.startsWith('http://') ||
          _historyImagePath!.startsWith('https://')) {
        imageWidget = Image.network(_historyImagePath!, fit: BoxFit.cover);
      } else if (!kIsWeb && File(_historyImagePath!).existsSync()) {
        imageWidget = Image.file(File(_historyImagePath!), fit: BoxFit.cover);
      }
    }

    if (imageWidget != null) {
      return ClipRRect(
        borderRadius: BorderRadius.circular(15),
        child: imageWidget,
      );
    }

    return const Center(
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Padding(
          padding: EdgeInsets.all(4),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            mainAxisAlignment: MainAxisAlignment.center,
            children: [
              Icon(Icons.check, color: Colors.white, size: 16),
              Text(
                'Foto\nKaryamu',
                textAlign: TextAlign.center,
                style: TextStyle(
                  color: Colors.white,
                  fontSize: 9.5,
                  height: 1.15,
                  fontWeight: FontWeight.bold,
                ),
              ),
            ],
          ),
        ),
      ),
    );
  }

  // Layar Hasil Penilaian Praktikum (mode riwayat menggunakan tampilan yang sama)
  Widget _buildHasilPenilaianView(BuildContext context, bool isDark) {
    return Scaffold(
      backgroundColor: isDark ? AppTheme.darkBackground : AppTheme.background,
      appBar: AppBar(
        backgroundColor: isDark ? AppTheme.darkSurface : Colors.white,
        elevation: 0,
        leading: IconButton(
          icon: const Icon(Icons.arrow_back),
          color: isDark ? Colors.white : AppTheme.textPrimary,
          onPressed: _handleResultBack,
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
              '${widget.module.headerTitle} - Hasil Praktikum',
              maxLines: 1,
              overflow: TextOverflow.ellipsis,
              style: AppTheme.satoshi(
                fontSize: 16,
                fontWeight: FontWeight.bold,
              ),
            ),
          ],
        ),
        centerTitle: true,
      ),
      body: ScanResultSheetContent(
        matches: _evaluatedMatches,
        category: _evaluatedCategory,
        photoPreview: _buildPracticePhotoThumbnail(),
        isPracticeMode: true,
        targetModuleTitle: widget.module.title.replaceAll('\n', ' '),
        isTargetMatched: _evaluatedTargetMatched,
        isPracticePassed: _evaluatedPassed,
        practiceFeedback: _evaluatedFeedback,
        onScanAgain: () {
          _playPracticeClick();
          _cleanTemporaryPhoto();
          setState(() {
            _resultEffectTriggered = false;
            _hasResult = false;
            _historyImagePath = null;
          });
        },
        onBackToHome: _returnToHome,
      ),
    );
  }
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
      canvas.drawLine(
        Offset(size.width * i / 3, 0),
        Offset(size.width * i / 3, size.height),
        p,
      );
      canvas.drawLine(
        Offset(0, size.height * i / 3),
        Offset(size.width, size.height * i / 3),
        p,
      );
    }
  }

  @override
  bool shouldRepaint(covariant CustomPainter old) => false;
}
