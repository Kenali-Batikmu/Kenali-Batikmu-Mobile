import 'dart:async';

import 'package:flutter/material.dart';
import 'package:provider/provider.dart';

import '../../core/theme/app_theme.dart';
import '../../core/tour/app_tour.dart';
import '../../providers/app_provider.dart';
import '../../widgets/kb_elastic_refresh.dart';
import '../../widgets/kb_header_bar.dart';
import '../../widgets/kb_module_card.dart';
import '../modules/module_detail_screen.dart';

class DashboardScreen extends StatefulWidget {
  final VoidCallback onOpenModules;
  final VoidCallback onOpenScan;
  final VoidCallback onOpenProfile;

  /// Kunci elemen yang disorot pada tur onboarding (opsional).
  final AppTourKeys? tourKeys;

  const DashboardScreen({
    super.key,
    required this.onOpenModules,
    required this.onOpenScan,
    required this.onOpenProfile,
    this.tourKeys,
  });

  @override
  State<DashboardScreen> createState() => _DashboardScreenState();
}

class _DashboardScreenState extends State<DashboardScreen> {
  final ScrollController _scrollController = ScrollController();
  late final PageController _pageController;
  Timer? _heroTimer;
  static const int _slideCount = 4;
  static const int _initialPage = 1000 * _slideCount;
  int _currentHeroPage = _initialPage;
  bool _isScrolledPast = false;

  // Foto untuk kartu modul.
  static const List<String> _motifPhotos = [
    'assets/images/batik_parang_kusumo.webp',
    'assets/images/batik_mega.webp',
    'assets/images/batik_parang.webp',
    'assets/images/batik_kawung.webp',
    'assets/images/batik_indo.webp',
    'assets/images/hero_sekar.webp',
  ];

  String _getPhotoForModule(String title, int idx) {
    final lower = title.toLowerCase();
    if (lower.contains('parang kusumo') || lower.contains('kusumo')) {
      return 'assets/images/batik_parang_kusumo.webp';
    } else if (lower.contains('mega') || lower.contains('mendung')) {
      return 'assets/images/batik_mega.webp';
    }
    return _motifPhotos[idx % _motifPhotos.length];
  }

  @override
  void initState() {
    super.initState();
    _pageController = PageController(initialPage: _initialPage);
    _scrollController.addListener(_onScroll);
    _startHeroTimer();
  }

  void _onScroll() {
    final offset =
        _scrollController.hasClients ? _scrollController.offset : 0.0;
    final isPast = offset > 120.0;
    if (isPast != _isScrolledPast) {
      setState(() {
        _isScrolledPast = isPast;
      });
    }
  }

  void _startHeroTimer() {
    _heroTimer?.cancel();
    _heroTimer = Timer.periodic(const Duration(seconds: 5), (timer) {
      if (!_pageController.hasClients) return;
      _pageController.nextPage(
        duration: const Duration(milliseconds: 500),
        curve: Curves.easeInOut,
      );
    });
  }

  @override
  void dispose() {
    _heroTimer?.cancel();
    _scrollController.removeListener(_onScroll);
    _pageController.dispose();
    _scrollController.dispose();
    super.dispose();
  }

  // ── Kartu Hero PageView Full-Bleed ───────────────────────────────────────
  Widget _buildHeroHeader(
    BuildContext context,
    String firstName,
    bool isDark,
    double safeTop,
    double heroHeight,
    double screenWidth,
  ) {
    return SizedBox(
      key: widget.tourKeys?.top,
      height: heroHeight,
      width: double.infinity,
      child: Stack(
        children: [
          PageView.builder(
            controller: _pageController,
            onPageChanged: (index) {
              setState(() {
                _currentHeroPage = index;
              });
              _startHeroTimer();
            },
            itemBuilder: (context, index) {
              final slideIndex = index % _slideCount;
              switch (slideIndex) {
                case 0:
                  return _buildSlide1(firstName, screenWidth);
                case 1:
                  return _buildBatikSlide(
                    title: 'Warisan Dunia',
                    description:
                        'Batik Indonesia diakui UNESCO sebagai Warisan Budaya Takbenda sejak 2009.',
                    tag: 'WARISAN BUDAYA',
                    icon: Icons.public_rounded,
                    imagePath: 'assets/images/batik_indo.webp',
                  );
                case 2:
                  return _buildBatikSlide(
                    title: 'Parang',
                    description:
                        'Motif tertua yang melambangkan kekuatan dan keteguhan hati.',
                    tag: 'MOTIF BATIK',
                    icon: Icons.waves_rounded,
                    imagePath: 'assets/images/batik_parang.webp',
                  );
                case 3:
                default:
                  return _buildBatikSlide(
                    title: 'Kawung',
                    description:
                        'Pola lingkaran yang melambangkan kesucian dan keadilan.',
                    tag: 'MOTIF BATIK',
                    icon: Icons.grain_rounded,
                    imagePath: 'assets/images/batik_kawung.webp',
                  );
              }
            },
          ),
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            height: safeTop + 76,
            child: IgnorePointer(
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.25),
                      Colors.transparent,
                    ],
                  ),
                ),
              ),
            ),
          ),
          Positioned(
            left: 0,
            right: 0,
            bottom: 48,
            child: Row(
              mainAxisAlignment: MainAxisAlignment.center,
              children: List.generate(_slideCount, (index) => _buildDot(index)),
            ),
          ),
        ],
      ),
    );
  }

  Widget _buildDot(int index) {
    final activeIndex = _currentHeroPage % _slideCount;
    final isActive = activeIndex == index;
    final isLightSlide = activeIndex == 0;

    final activeColor =
        isLightSlide ? const Color(0xFFC4882F) : const Color(0xFFE8C98A);
    final inactiveColor = isLightSlide
        ? Colors.grey.shade500.withValues(alpha: 0.5)
        : const Color(0xFFE8C98A).withValues(alpha: 0.35);

    return GestureDetector(
      onTap: () {
        if (!_pageController.hasClients) return;
        final currentPage = _pageController.page?.round() ?? _currentHeroPage;
        final currentMod = currentPage % _slideCount;
        final forwardDiff = (index - currentMod + _slideCount) % _slideCount;
        if (forwardDiff != 0) {
          _pageController.animateToPage(
            currentPage + forwardDiff,
            duration: const Duration(milliseconds: 400),
            curve: Curves.easeInOut,
          );
        }
      },
      child: AnimatedContainer(
        duration: const Duration(milliseconds: 260),
        curve: Curves.easeOutCubic,
        margin: const EdgeInsets.symmetric(horizontal: 3.5),
        width: isActive ? 22 : 6,
        height: 6,
        decoration: BoxDecoration(
          color: isActive ? activeColor : inactiveColor,
          borderRadius: BorderRadius.circular(3),
        ),
      ),
    );
  }

  Widget _buildSlide1(String firstName, double screenWidth) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Image.asset(
          'assets/images/hero_sekar.webp',
          fit: BoxFit.cover,
          alignment: const Alignment(0.6, 0.3),
        ),
        Align(
          alignment: const Alignment(-1, 0.30),
          child: Padding(
            padding: const EdgeInsets.only(left: 24),
            child: ConstrainedBox(
              constraints: BoxConstraints(maxWidth: screenWidth * 0.55),
              child: Column(
                mainAxisSize: MainAxisSize.min,
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(
                    'Selamat Datang,',
                    style: AppTheme.notoSerif(
                      fontSize: 20,
                      fontWeight: FontWeight.bold,
                      color: const Color(0xFF4A2F1D),
                      height: 1.2,
                    ),
                    maxLines: 1,
                    softWrap: false,
                  ),
                  Text(
                    '$firstName!',
                    style: AppTheme.notoSerif(
                      fontSize: 26,
                      fontWeight: FontWeight.bold,
                      color: const Color(0xFF4A2F1D),
                      height: 1.2,
                    ),
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  const SizedBox(height: 8),
                  Text(
                    'Yuk, lanjutkan perjalananmu mengenal warisan batik Nusantara hari ini.',
                    style: AppTheme.plusJakartaSans(
                      fontSize: 12.5,
                      fontWeight: FontWeight.w500,
                      color: const Color(0xFF6B4A33),
                      height: 1.4,
                    ),
                    maxLines: 3,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }

  Widget _buildBatikSlide({
    required String title,
    required String description,
    String? tag,
    IconData? icon,
    String? imagePath,
  }) {
    const fallback = CustomPaint(
      painter: _KawungHeroPainter(
        color: Color(0xFFE8C98A),
        opacity: 0.18,
      ),
    );

    return Stack(
      fit: StackFit.expand,
      children: [
        Container(
          color: const Color(0xFF2E1911),
          child: imagePath == null
              ? fallback
              : Image.asset(
                  imagePath,
                  fit: BoxFit.cover,
                  width: double.infinity,
                  height: double.infinity,
                  errorBuilder: (context, error, stackTrace) => fallback,
                ),
        ),
        Positioned.fill(
          child: Container(
            decoration: BoxDecoration(
              gradient: LinearGradient(
                begin: Alignment.topCenter,
                end: Alignment.bottomCenter,
                colors: [
                  Colors.black.withValues(alpha: 0.15),
                  Colors.black.withValues(alpha: 0.40),
                  Colors.black.withValues(alpha: 0.85),
                ],
                stops: const [0.15, 0.55, 1.0],
              ),
            ),
          ),
        ),
        if (icon != null && imagePath == null)
          Positioned(
            top: 75,
            right: 24,
            child: Icon(
              icon,
              size: 60,
              color: const Color(0xFFE8C98A).withValues(alpha: 0.14),
            ),
          ),
        Padding(
          padding: const EdgeInsets.fromLTRB(24, 0, 24, 60),
          child: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            mainAxisAlignment: MainAxisAlignment.end,
            children: [
              if (tag != null) ...[
                Container(
                  padding:
                      const EdgeInsets.symmetric(horizontal: 10, vertical: 4),
                  decoration: BoxDecoration(
                    color: const Color(0xFFE8C98A).withValues(alpha: 0.18),
                    borderRadius: BorderRadius.circular(10),
                    border: Border.all(
                      color: const Color(0xFFE8C98A).withValues(alpha: 0.35),
                      width: 0.8,
                    ),
                  ),
                  child: Text(
                    tag,
                    style: AppTheme.plusJakartaSans(
                      fontSize: 10,
                      fontWeight: FontWeight.w700,
                      color: const Color(0xFFE8C98A),
                      letterSpacing: 0.8,
                    ),
                  ),
                ),
                const SizedBox(height: 8),
              ],
              Text(
                title,
                style: AppTheme.notoSerif(
                  fontSize: 22,
                  fontWeight: FontWeight.bold,
                  color: Colors.white,
                  letterSpacing: 0.2,
                  height: 1.2,
                ),
                softWrap: true,
              ),
              const SizedBox(height: 6),
              Text(
                description,
                style: AppTheme.plusJakartaSans(
                  fontSize: 13,
                  fontWeight: FontWeight.w400,
                  color: Colors.white.withValues(alpha: 0.92),
                  height: 1.4,
                ),
                softWrap: true,
                maxLines: 2,
                overflow: TextOverflow.ellipsis,
              ),
            ],
          ),
        ),
      ],
    );
  }

  // ── Kartu foto + label, judul, dan nomor modul ──
  Widget _buildPhotoCard({
    required String imagePath,
    required String title,
    required String subtitle,
    required VoidCallback onTap,
  }) {
    return Container(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(16),
        boxShadow: [
          BoxShadow(
            color: Colors.black.withValues(alpha: 0.12),
            blurRadius: 10,
            offset: const Offset(0, 4),
          ),
        ],
      ),
      child: ClipRRect(
        borderRadius: BorderRadius.circular(16),
        child: Stack(
          fit: StackFit.expand,
          children: [
            Image.asset(
              imagePath,
              fit: BoxFit.cover,
              errorBuilder: (context, error, stackTrace) => Container(
                color: const Color(0xFF382516),
                child: const CustomPaint(
                  painter: _KawungHeroPainter(
                    color: Color(0xFFE8C98A),
                    opacity: 0.18,
                  ),
                ),
              ),
            ),
            Positioned.fill(
              child: DecoratedBox(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.transparent,
                      Colors.black.withValues(alpha: 0.75),
                    ],
                    stops: const [0.45, 1.0],
                  ),
                ),
              ),
            ),
            Positioned(
              top: 10,
              left: 10,
              child: Container(
                padding:
                    const EdgeInsets.symmetric(horizontal: 8, vertical: 3),
                decoration: BoxDecoration(
                  color: Colors.black.withValues(alpha: 0.4),
                  borderRadius: BorderRadius.circular(8),
                ),
                child: Text(
                  'Batik Klasik',
                  style: AppTheme.satoshi(
                    fontSize: 9,
                    fontWeight: FontWeight.bold,
                    color: AppTheme.accentGold,
                  ),
                ),
              ),
            ),
            Positioned(
              left: 12,
              right: 12,
              bottom: 12,
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    title,
                    maxLines: 2,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.satoshi(
                      fontSize: 14,
                      fontWeight: FontWeight.bold,
                      color: Colors.white,
                    ),
                  ),
                  const SizedBox(height: 2),
                  Text(
                    subtitle,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: AppTheme.inter(fontSize: 10, color: Colors.white70),
                  ),
                ],
              ),
            ),
            Material(
              color: Colors.transparent,
              child: InkWell(onTap: onTap),
            ),
          ],
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final isDark = Theme.of(context).brightness == Brightness.dark;
    final provider = context.watch<AppProvider>();
    final user = provider.currentUser;
    final screenWidth = MediaQuery.of(context).size.width;
    final screenHeight = MediaQuery.of(context).size.height;
    final safeTop = MediaQuery.of(context).padding.top;
    final bgColor = isDark ? AppTheme.darkBackground : const Color(0xFFFBF3E3);

    final heroHeight = (screenHeight * 0.40).clamp(310.0, 360.0);

    final firstName = (user?.name.isNotEmpty ?? false)
        ? user!.name.split(' ').first
        : (user?.email.split('@').first ?? 'Kawan');

    return Scaffold(
      backgroundColor: bgColor,
      body: Stack(
        children: [
          // ── Konten scrollable dengan elastic pull-to-refresh ──
          MediaQuery.removePadding(
            context: context,
            removeTop: true,
            child: KbElasticRefresh(
              topOffset: safeTop + 58,
              onRefresh: () => KbElasticRefresh.runAppRefresh(context),
              child: SingleChildScrollView(
                controller: _scrollController,
                physics: const BouncingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics(),
                ),
                padding: const EdgeInsets.only(bottom: 120),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  _buildHeroHeader(
                    context,
                    firstName,
                    isDark,
                    safeTop,
                    heroHeight,
                    screenWidth,
                  ),

                  // ── Lembar konten naik 32 px menimpa bawah hero ──
                  Transform.translate(
                    offset: const Offset(0, -32),
                    child: Column(
                      children: [
                        CustomPaint(
                          painter: _WaveTopPainter(
                            fill: bgColor,
                            lineColor: const Color(0xFFE8C98A),
                          ),
                          size: const Size(double.infinity, 32),
                        ),
                        Container(
                          width: double.infinity,
                          color: bgColor,
                          padding: const EdgeInsets.only(top: 12),
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // ── Header Riwayat Belajar ──
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 16),
                                child: Text(
                                  'Riwayat Belajar',
                                  style: AppTheme.satoshi(
                                    fontSize: 18,
                                    fontWeight: FontWeight.bold,
                                    color: const Color(0xFF4A2F1D),
                                  ),
                                ),
                              ),
                              const SizedBox(height: 14),

                              // ── Riwayat Belajar: modul yang memiliki riwayat aktivitas atau sedang dikerjakan ──
                              Builder(
                                builder: (_) {
                                  if (provider.modules.isEmpty) {
                                    return Padding(
                                      padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
                                      child: Container(
                                        height: 140,
                                        decoration: BoxDecoration(
                                          color: isDark ? AppTheme.darkSurface : const Color(0xFFFFFDF8),
                                          borderRadius: BorderRadius.circular(20),
                                          border: Border.all(
                                            color: isDark ? AppTheme.darkBorder : const Color(0xFFE5D3B8),
                                          ),
                                        ),
                                        child: Center(
                                          child: SizedBox(
                                            width: 24,
                                            height: 24,
                                            child: CircularProgressIndicator(
                                              strokeWidth: 2,
                                              valueColor: AlwaysStoppedAnimation<Color>(
                                                isDark ? AppTheme.accentGold : AppTheme.primary,
                                              ),
                                            ),
                                          ),
                                        ),
                                      ),
                                    );
                                  }

                                  final activeModules = provider.modules
                                      .where((m) =>
                                          m.progressPercent > 0 ||
                                          m.quizScore != null ||
                                          m.practiceScore != null ||
                                          m.quizDone ||
                                          m.practiceDone)
                                      .toList()
                                    ..sort((a, b) {
                                      if (a.progressPercent < 100 && b.progressPercent >= 100) return -1;
                                      if (a.progressPercent >= 100 && b.progressPercent < 100) return 1;
                                      return b.progressPercent.compareTo(a.progressPercent);
                                    });

                                  if (activeModules.isNotEmpty) {
                                    return _RiwayatSlider(
                                      modules: activeModules.take(5).toList(),
                                      isDark: isDark,
                                    );
                                  }

                                  final notStarted = provider.modules
                                      .where((m) => m.progressPercent == 0)
                                      .toList()
                                    ..sort((a, b) =>
                                        a.orderNo.compareTo(b.orderNo));

                                  if (notStarted.isNotEmpty) {
                                    // Tombol "Mulai belajar" inilah yang disorot pada tur
                                    return KbModuleCard(
                                      module: notStarted.first,
                                      isDark: isDark,
                                      actionKey: widget.tourKeys?.learnButton,
                                    );
                                  }

                                  final done = provider.modules
                                      .where((m) => m.progressPercent == 100)
                                      .toList();
                                  final last = done.isNotEmpty
                                      ? done.last
                                      : provider.modules.firstOrNull;
                                  if (last == null) return const SizedBox.shrink();
                                  return KbModuleCard(
                                    module: last,
                                    isDark: isDark,
                                  );
                                },
                              ),
                              const SizedBox(height: 24),

                              // ── Header Modul Kenali Batikmu ──
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 16),
                                child: Row(
                                  mainAxisAlignment:
                                      MainAxisAlignment.spaceBetween,
                                  children: [
                                    Expanded(
                                      child: Text(
                                        'Modul Kenali Batikmu',
                                        style: AppTheme.satoshi(
                                          fontSize: 18,
                                          fontWeight: FontWeight.bold,
                                          color: const Color(0xFF4A2F1D),
                                        ),
                                        maxLines: 1,
                                        overflow: TextOverflow.ellipsis,
                                      ),
                                    ),
                                    const SizedBox(width: 8),
                                    GestureDetector(
                                      onTap: widget.onOpenModules,
                                      child: Text(
                                        'Lihat Semua',
                                        style: AppTheme.inter(
                                          fontSize: 13,
                                          fontWeight: FontWeight.w600,
                                          color: AppTheme.primary,
                                        ),
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 14),

                              // ── Grid foto (2 kolom) ──
                              Padding(
                                padding:
                                    const EdgeInsets.symmetric(horizontal: 16),
                                child: GridView.builder(
                                  shrinkWrap: true,
                                  physics: const NeverScrollableScrollPhysics(),
                                  padding: EdgeInsets.zero,
                                  itemCount: provider.modules.length > 4
                                      ? 4
                                      : provider.modules.length,
                                  gridDelegate:
                                      const SliverGridDelegateWithFixedCrossAxisCount(
                                    crossAxisCount: 2,
                                    mainAxisSpacing: 12,
                                    crossAxisSpacing: 12,
                                    childAspectRatio: 1,
                                  ),
                                  itemBuilder: (ctx, idx) {
                                    final m = provider.modules[idx];
                                    return _buildPhotoCard(
                                      imagePath:
                                          _getPhotoForModule(m.title, idx),
                                      title: m.title.split('\n').first,
                                      subtitle: 'Modul ${m.orderNo}',
                                      onTap: () {
                                        Navigator.push(
                                          context,
                                          MaterialPageRoute(
                                            builder: (_) =>
                                                ModuleDetailScreen(module: m),
                                          ),
                                        );
                                      },
                                    );
                                  },
                                ),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                  ),
                ],
              ),
            ),
            ),
          ),

          // ── Sticky app bar ──
          Positioned(
            top: 0,
            left: 0,
            right: 0,
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 250),
              curve: Curves.easeInOut,
              padding: EdgeInsets.only(top: safeTop + 12, bottom: 12),
              decoration: BoxDecoration(
                color: _isScrolledPast ? bgColor : Colors.transparent,
                boxShadow: _isScrolledPast
                    ? [
                        BoxShadow(
                          color: Colors.black.withValues(alpha: 0.08),
                          blurRadius: 10,
                          offset: const Offset(0, 4),
                        ),
                      ]
                    : null,
              ),
              child: _buildTopBar(context),
            ),
          ),
        ],
      ),
    );
  }

  // ── Top bar: logo di kiri, avatar profil di kanan (menggunakan KbHeaderBar) ──
  Widget _buildTopBar(BuildContext context) {
    final provider = context.watch<AppProvider>();
    final user = provider.currentUser;

    return KbHeaderBar(
      user: user,
      onOpenProfile: widget.onOpenProfile,
      showSearch: false,
      padding: const EdgeInsets.symmetric(horizontal: 16),
      avatarKey: widget.tourKeys?.profileAvatar,
    );
  }
}

/// Motif kawung untuk latar slide hero dan kartu foto cadangan.
class _KawungHeroPainter extends CustomPainter {
  final Color color;
  final double opacity;
  const _KawungHeroPainter({required this.color, this.opacity = 1});

  static const double cell = 26;

  @override
  void paint(Canvas canvas, Size size) {
    canvas.clipRect(Offset.zero & size);

    final line = Paint()
      ..color = color.withValues(alpha: opacity)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1;
    final dot = Paint()..color = color.withValues(alpha: opacity);

    final long = cell / 2;
    final short = cell * 0.31;
    final q = cell / 4;

    for (double y = 0; y < size.height; y += cell) {
      for (double x = 0; x < size.width; x += cell) {
        final c = Offset(x + cell / 2, y + cell / 2);
        canvas.drawOval(
          Rect.fromCenter(
              center: c.translate(0, -q), width: short, height: long),
          line,
        );
        canvas.drawOval(
          Rect.fromCenter(
              center: c.translate(0, q), width: short, height: long),
          line,
        );
        canvas.drawOval(
          Rect.fromCenter(
              center: c.translate(-q, 0), width: long, height: short),
          line,
        );
        canvas.drawOval(
          Rect.fromCenter(
              center: c.translate(q, 0), width: long, height: short),
          line,
        );
        canvas.drawCircle(c, 1.5, dot);
      }
    }
  }

  @override
  bool shouldRepaint(covariant _KawungHeroPainter old) =>
      old.color != color || old.opacity != opacity;
}

// ── Painter gelombang + garis emas ───────────────────────────────────
class _WaveTopPainter extends CustomPainter {
  final Color fill;
  final Color lineColor;

  const _WaveTopPainter({required this.fill, required this.lineColor});

  @override
  void paint(Canvas canvas, Size size) {
    const double amp = 16;
    final w = size.width;
    final h = size.height;

    final wavePath = Path()
      ..moveTo(0, amp)
      ..cubicTo(w * 0.12, 0, w * 0.24, amp * 2, w * 0.5, amp)
      ..cubicTo(w * 0.76, 0, w * 0.88, amp * 2, w, amp);

    final fillPath = Path.from(wavePath)
      ..lineTo(w, h)
      ..lineTo(0, h)
      ..close();

    canvas.drawPath(fillPath, Paint()..color = fill);
    canvas.drawPath(
      wavePath,
      Paint()
        ..color = lineColor
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.5
        ..strokeCap = StrokeCap.round,
    );
  }

  @override
  bool shouldRepaint(covariant _WaveTopPainter old) =>
      old.fill != fill || old.lineColor != lineColor;
}

// ── Slide Riwayat Belajar: 1 kartu per halaman + indikator ──────────
class _RiwayatSlider extends StatefulWidget {
  final List<dynamic> modules;
  final bool isDark;

  const _RiwayatSlider({required this.modules, required this.isDark});

  @override
  State<_RiwayatSlider> createState() => _RiwayatSliderState();
}

class _RiwayatSliderState extends State<_RiwayatSlider> {
  final ScrollController _ctrl = ScrollController();
  int _index = 0;

  @override
  void initState() {
    super.initState();
    _ctrl.addListener(() {
      if (!_ctrl.hasClients) return;
      final w = _ctrl.position.viewportDimension;
      if (w == 0) return;
      final i = (_ctrl.offset / w).round().clamp(0, widget.modules.length - 1);
      if (i != _index) setState(() => _index = i);
    });
  }

  @override
  void dispose() {
    _ctrl.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final width = MediaQuery.of(context).size.width;
    final count = widget.modules.length;

    return Column(
      children: [
        SingleChildScrollView(
          controller: _ctrl,
          scrollDirection: Axis.horizontal,
          physics: const PageScrollPhysics(),
          child: IntrinsicHeight(
            child: Row(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                for (final m in widget.modules)
                  SizedBox(
                    width: width,
                    child: KbModuleCard(module: m, isDark: widget.isDark),
                  ),
              ],
            ),
          ),
        ),
        if (count > 1) ...[
          const SizedBox(height: 10),
          Row(
            mainAxisAlignment: MainAxisAlignment.center,
            children: List.generate(count, (i) {
              final active = i == _index;
              return AnimatedContainer(
                duration: const Duration(milliseconds: 250),
                margin: const EdgeInsets.symmetric(horizontal: 3.5),
                width: active ? 22 : 6,
                height: 6,
                decoration: BoxDecoration(
                  color: active
                      ? const Color(0xFFC4882F)
                      : const Color(0xFFC4882F).withValues(alpha: 0.3),
                  borderRadius: BorderRadius.circular(3),
                ),
              );
            }),
          ),
        ],
      ],
    );
  }
}