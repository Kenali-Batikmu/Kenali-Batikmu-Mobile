import 'dart:async';
import 'dart:ui';
import 'package:flutter/material.dart';
import 'package:provider/provider.dart';
import '../../core/theme/app_theme.dart';
import '../../providers/app_provider.dart';
import '../../providers/auth_provider.dart';
import '../dashboard/main_navigation_screen.dart';
import '../legal/terms_and_privacy_screen.dart';
import 'widgets/otp_verification_step.dart';

class RegisterScreen extends StatefulWidget {
  const RegisterScreen({super.key});

  @override
  State<RegisterScreen> createState() => _RegisterScreenState();
}

class _RegisterScreenState extends State<RegisterScreen> {
  static const int _otpLength = 6;

  final _nameController = TextEditingController();
  final _emailController = TextEditingController();
  final _passwordController = TextEditingController();
  bool _obscurePassword = true;
  bool _agreeToTerms = false;
  final _formKey = GlobalKey<FormState>();

  int _currentStep = 0; // 0: Form Pendaftaran, 1: Verifikasi OTP 6-digit
  final List<TextEditingController> _otpControllers =
      List.generate(_otpLength, (_) => TextEditingController());
  final List<FocusNode> _otpFocusNodes =
      List.generate(_otpLength, (_) => FocusNode());

  Timer? _countdownTimer;
  int _resendSeconds = 60;
  bool _canResend = false;
  String? _deliveryNotice;

  @override
  void dispose() {
    _nameController.dispose();
    _emailController.dispose();
    _passwordController.dispose();
    for (final c in _otpControllers) {
      c.dispose();
    }
    for (final fn in _otpFocusNodes) {
      fn.dispose();
    }
    _countdownTimer?.cancel();
    super.dispose();
  }

  void _startResendTimer() {
    _countdownTimer?.cancel();
    setState(() {
      _resendSeconds = 60;
      _canResend = false;
    });

    _countdownTimer = Timer.periodic(const Duration(seconds: 1), (timer) {
      if (!mounted) {
        timer.cancel();
        return;
      }
      if (_resendSeconds > 1) {
        setState(() => _resendSeconds--);
      } else {
        timer.cancel();
        setState(() => _canResend = true);
      }
    });
  }

  void _showSnack(String message, {required Color backgroundColor}) {
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(
        content: Text(
          message,
          style: AppTheme.plusJakartaSans(color: Colors.white),
        ),
        backgroundColor: backgroundColor,
        behavior: SnackBarBehavior.floating,
      ),
    );
  }

  Future<void> _handleRegister() async {
    if (!_formKey.currentState!.validate()) return;

    if (!_agreeToTerms) {
      _showSnack(
        'Silakan centang persetujuan Syarat & Kebijakan Privasi terlebih dahulu',
        backgroundColor: AppTheme.error,
      );
      return;
    }

    FocusScope.of(context).unfocus();
    final provider = Provider.of<AppProvider>(context, listen: false);
    final result = await provider.requestRegistrationOtp(
      name: _nameController.text,
      email: _emailController.text,
      password: _passwordController.text,
    );

    if (!mounted) return;

    if (result.isSuccess) {
      for (final c in _otpControllers) {
        c.clear();
      }
      final targetEmail = _emailController.text.trim();
      setState(() {
        _deliveryNotice = 'Kode verifikasi 6-digit telah dikirim ke $targetEmail';
        _currentStep = 1;
      });
      _startResendTimer();
      _showSnack(
        'Kode verifikasi dikirim ke $targetEmail',
        backgroundColor: const Color(0xFFC07F35),
      );
      Future.delayed(const Duration(milliseconds: 300), () {
        if (mounted) _otpFocusNodes[0].requestFocus();
      });
    } else {
      _showSnack(
        provider.errorMessage ?? result.message,
        backgroundColor: AppTheme.error,
      );
    }
  }

  Future<void> _handleResendOtp() async {
    final provider = Provider.of<AppProvider>(context, listen: false);
    if (provider.isLoading) return;

    final result = await provider.resendRegistrationOtp();
    if (!mounted) return;

    if (result.isSuccess) {
      for (final c in _otpControllers) {
        c.clear();
      }
      final targetEmail = _emailController.text.trim();
      setState(() {
        _deliveryNotice = 'Kode verifikasi baru telah dikirim ke $targetEmail';
      });
      _startResendTimer();
      _showSnack(
        'Kode verifikasi baru telah dikirim ke $targetEmail',
        backgroundColor: const Color(0xFFC07F35),
      );
      Future.delayed(const Duration(milliseconds: 200), () {
        if (mounted) _otpFocusNodes[0].requestFocus();
      });
    } else {
      _showSnack(
        provider.errorMessage ?? result.message,
        backgroundColor: AppTheme.error,
      );
    }
  }

  Future<void> _handleVerifyOtp() async {
    final provider = Provider.of<AppProvider>(context, listen: false);
    if (provider.isLoading) return;

    final enteredOtp = _otpControllers.map((c) => c.text).join();
    if (enteredOtp.length < _otpLength) {
      _showSnack(
        'Silakan masukkan $_otpLength-digit kode verifikasi lengkap.',
        backgroundColor: AppTheme.warning,
      );
      return;
    }

    FocusScope.of(context).unfocus();
    final success = await provider.verifyRegistrationOtpAndCreateAccount(enteredOtp);
    if (!mounted) return;

    if (success) {
      _countdownTimer?.cancel();
      Navigator.of(context).pushAndRemoveUntil(
        MaterialPageRoute(builder: (_) => const MainNavigationScreen()),
        (route) => false,
      );
    } else {
      _showSnack(
        provider.errorMessage ?? 'Kode verifikasi salah.',
        backgroundColor: AppTheme.error,
      );
    }
  }

  void _backToFormStep() {
    _countdownTimer?.cancel();
    Provider.of<AppProvider>(context, listen: false).clearPendingRegistration();
    setState(() {
      _currentStep = 0;
      _deliveryNotice = null;
    });
  }

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<AppProvider>();
    final viewInsetsBottom = MediaQuery.viewInsetsOf(context).bottom;
    final bottomPadding = MediaQuery.paddingOf(context).bottom;

    return PopScope(
      canPop: _currentStep == 0,
      onPopInvokedWithResult: (didPop, result) {
        if (!didPop && _currentStep > 0) {
          _backToFormStep();
        }
      },
      child: Scaffold(
      resizeToAvoidBottomInset: false,
      backgroundColor: const Color(0xFFFBF8F3),
      body: SizedBox.expand(
        child: Stack(
          fit: StackFit.expand,
          children: [
            // 1. Background Image Ilustrasi Studio Batik (Penuh 100% Layar Tanpa Terpotong)
            Positioned.fill(
              child: Image.asset(
                'assets/images/login_bg.webp',
                fit: BoxFit.cover,
                alignment: Alignment.topCenter,
              ),
            ),

            // 2. Ambient Warm Light Gradient Overlay untuk Kontras & Kelembutan
            Positioned.fill(
              child: Container(
                decoration: BoxDecoration(
                  gradient: LinearGradient(
                    begin: Alignment.topCenter,
                    end: Alignment.bottomCenter,
                    colors: [
                      Colors.black.withValues(alpha: 0.05),
                      const Color(0xFFFBF8F3).withValues(alpha: 0.15),
                      const Color(0xFFFBF8F3).withValues(alpha: 0.40),
                    ],
                  ),
                ),
              ),
            ),

            // 3. Konten Utama Layar Daftar (Full Height & Scrollable)
            SafeArea(
              child: LayoutBuilder(
                builder: (context, constraints) {
                  return SingleChildScrollView(
                    physics: const BouncingScrollPhysics(),
                    keyboardDismissBehavior: ScrollViewKeyboardDismissBehavior.onDrag,
                    padding: EdgeInsets.fromLTRB(
                      22,
                      14,
                      22,
                      viewInsetsBottom > 0
                          ? viewInsetsBottom + 20
                          : (bottomPadding > 0 ? bottomPadding + 12 : 24),
                    ),
                    child: ConstrainedBox(
                      constraints: BoxConstraints(
                        minHeight: constraints.maxHeight - 28,
                      ),
                      child: Form(
                key: _formKey,
                child: Column(
                  children: [
                    const SizedBox(height: 12),

                    // Icon App Header (Rounded Box Cokelat dengan Motif Canting & Star Sparkle)
                    Center(
                      child: Stack(
                        alignment: Alignment.center,
                        children: [
                          // Motif Daun/Canting Cantik
                          Image.asset(
                            'assets/images/logo_1.webp',
                            width: 80,
                            height: 80,
                            fit: BoxFit.contain,
                          ),
                          // Sparkle Bintang 4 Titik di Pojok Kanan Atas
                          const Positioned(
                            top: 6,
                            right: 10,
                            child: Icon(
                              Icons.auto_awesome,
                              size: 20,
                              color: Color.fromARGB(255, 243, 162, 0),
                            ),
                          ),
                        ],
                      ),
                    ),
                    const SizedBox(height: 16),

                    // Divider Header "K E N A L I   B A T I K M U"
                    Row(
                      children: [
                        Expanded(
                          child: Container(
                            height: 1,
                            color: const Color(0xFF7D6C5D).withValues(alpha: 0.4),
                          ),
                        ),
                        Flexible(
                          flex: 2,
                          child: Padding(
                            padding: const EdgeInsets.symmetric(horizontal: 10),
                            child: FittedBox(
                              fit: BoxFit.scaleDown,
                              child: Text(
                                'K E N A L I   B A T I K M U',
                                style: AppTheme.plusJakartaSans(
                                  fontSize: 11,
                                  fontWeight: FontWeight.bold,
                                  letterSpacing: 2.8,
                                  color: const Color(0xFF4A3828),
                                ),
                              ),
                            ),
                          ),
                        ),
                        Expanded(
                          child: Container(
                            height: 1,
                            color: const Color(0xFF7D6C5D).withValues(alpha: 0.4),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 14),

                    // Judul Utama dengan Hiasan Daun Emas Kiri & Kanan
                    Stack(
                      alignment: Alignment.center,
                      clipBehavior: Clip.none,
                      children: [
                        // Daun Hiasan Kiri
                        Positioned(
                          left: 5,
                          top: 18,
                          child: Transform.rotate(
                            angle: -0.6,
                            child: Transform.flip(
                              flipX: true,
                              child: Image.asset(
                                'assets/images/leafe_1.webp',
                                width: 50,
                                height: 50,
                              ),
                            ),
                          ),
                        ),
                        // Daun Hiasan Kanan
                        Positioned(
                          right: 5,
                          top: 18,
                          child: Transform.rotate(
                            angle: 0.6,
                            child: Image.asset(
                              'assets/images/leafe_1.webp',
                              width: 50,
                              height: 50,
                            ),
                          ),
                        ),

                        // Teks Judul Besar (Noto Serif)
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 20),
                          child: Text.rich(
                            TextSpan(
                              children: [
                                TextSpan(
                                  text: 'B',
                                  style: AppTheme.notoSerif(
                                    fontSize: 32,
                                    fontWeight: FontWeight.bold,
                                    color: const Color(0xFFC07F35),
                                    height: 1.15,
                                  ),
                                ),
                                TextSpan(
                                  text: 'ergabung\n',
                                  style: AppTheme.notoSerif(
                                    fontSize: 32,
                                    fontWeight: FontWeight.bold,
                                    color: const Color(0xFF2C1B10),
                                    height: 1.15,
                                  ),
                                ),
                                TextSpan(
                                  text: 'Merawat\n',
                                  style: AppTheme.notoSerif(
                                    fontSize: 32,
                                    fontWeight: FontWeight.bold,
                                    color: const Color(0xFF2C1B10),
                                    height: 1.15,
                                  ),
                                ),
                                TextSpan(
                                  text: 'Batik Nusantara',
                                  style: AppTheme.notoSerif(
                                    fontSize: 32,
                                    fontWeight: FontWeight.bold,
                                    color: const Color(0xFF2C1B10),
                                    height: 1.15,
                                  ),
                                ),
                              ],
                            ),
                            textAlign: TextAlign.center,
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // Subtitle Penjelasan
                    Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 16),
                      child: Text(
                        'Mulai perjalanan belajar mencanting & mengeksplorasi ragam motif batik nusantara bersama kami.',
                        textAlign: TextAlign.center,
                        style: AppTheme.plusJakartaSans(
                          fontSize: 13,
                          fontWeight: FontWeight.w400,
                          color: const Color(0xFF55473C),
                          height: 1.45,
                        ),
                      ),
                    ),
                    const SizedBox(height: 24),

                    // Glassmorphism Card Form Pendaftaran
                    Center(
                      child: ConstrainedBox(
                        constraints: const BoxConstraints(maxWidth: 440),
                        child: ClipRRect(
                      borderRadius: BorderRadius.circular(32),
                      child: BackdropFilter(
                        filter: ImageFilter.blur(sigmaX: 12, sigmaY: 12),
                        child: Container(
                          padding: const EdgeInsets.symmetric(horizontal: 22, vertical: 26),
                          decoration: BoxDecoration(
                            color: const Color(0xFFFFFDF8).withValues(alpha: 0.93),
                            borderRadius: BorderRadius.circular(32),
                            border: Border.all(
                              color: Colors.white.withValues(alpha: 0.95),
                              width: 1.8,
                            ),
                            boxShadow: [
                              BoxShadow(
                                color: const Color(0xFF4A2E1B).withValues(alpha: 0.08),
                                blurRadius: 28,
                                offset: const Offset(0, 12),
                              ),
                              BoxShadow(
                                color: Colors.white.withValues(alpha: 0.7),
                                blurRadius: 8,
                                offset: const Offset(0, -2),
                              ),
                            ],
                          ),
                          child: _currentStep == 1
                              ? OtpVerificationStep(
                                  otpLength: _otpLength,
                                  title: 'Verifikasi Email',
                                  subtitle: 'Langkah 2 dari 2',
                                  email: _emailController.text,
                                  otpControllers: _otpControllers,
                                  otpFocusNodes: _otpFocusNodes,
                                  onVerifyOtp: _handleVerifyOtp,
                                  onResendOtp: _handleResendOtp,
                                  onChangeEmail: _backToFormStep,
                                  resendSeconds: _resendSeconds,
                                  canResend: _canResend,
                                  isLoading: provider.isLoading,
                                  deliveryNotice: _deliveryNotice,
                                  verifyButtonText: 'Verifikasi & Buat Akun',
                                  changeEmailText: 'Ubah Data / Email',
                                )
                              : Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              // Label Nama Lengkap
                              Text(
                                'Nama Lengkap',
                                style: AppTheme.plusJakartaSans(
                                  fontSize: 14,
                                  fontWeight: FontWeight.bold,
                                  color: const Color(0xFF2C221A),
                                ),
                              ),
                              const SizedBox(height: 8),

                              // Form Field Nama Lengkap
                              TextFormField(
                                controller: _nameController,
                                style: AppTheme.plusJakartaSans(
                                  fontSize: 14,
                                  color: const Color(0xFF2C221A),
                                ),
                                decoration: InputDecoration(
                                  filled: true,
                                  fillColor: const Color(0xFFF7F3EA),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
                                  prefixIcon: const Icon(
                                    Icons.person_outline_rounded,
                                    color: Color(0xFF8A7D70),
                                    size: 21,
                                  ),
                                  hintText: 'cth. Sekar Ayu Kinanti',
                                  hintStyle: AppTheme.plusJakartaSans(
                                    color: const Color(0xFFA09486),
                                    fontSize: 13.5,
                                  ),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(16),
                                    borderSide: const BorderSide(color: Color(0xFFE8DFC8), width: 1.2),
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(16),
                                    borderSide: const BorderSide(color: Color(0xFFE8DFC8), width: 1.2),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(16),
                                    borderSide: const BorderSide(color: AppTheme.primary, width: 1.6),
                                  ),
                                ),
                                validator: (value) {
                                  if (value == null || value.trim().isEmpty) {
                                    return 'Nama lengkap tidak boleh kosong';
                                  }
                                  if (value.trim().length < 2) {
                                    return 'Nama terlalu pendek';
                                  }
                                  return null;
                                },
                              ),
                              const SizedBox(height: 18),

                              // Label Email
                              Text(
                                'Email',
                                style: AppTheme.plusJakartaSans(
                                  fontSize: 14,
                                  fontWeight: FontWeight.bold,
                                  color: const Color(0xFF2C221A),
                                ),
                              ),
                              const SizedBox(height: 8),

                              // Form Field Email
                              TextFormField(
                                controller: _emailController,
                                keyboardType: TextInputType.emailAddress,
                                style: AppTheme.plusJakartaSans(
                                  fontSize: 14,
                                  color: const Color(0xFF2C221A),
                                ),
                                decoration: InputDecoration(
                                  filled: true,
                                  fillColor: const Color(0xFFF7F3EA),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
                                  prefixIcon: const Icon(
                                    Icons.mail_outline_rounded,
                                    color: Color(0xFF8A7D70),
                                    size: 21,
                                  ),
                                  hintText: 'nama@email.com',
                                  hintStyle: AppTheme.plusJakartaSans(
                                    color: const Color(0xFFA09486),
                                    fontSize: 13.5,
                                  ),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(16),
                                    borderSide: const BorderSide(color: Color(0xFFE8DFC8), width: 1.2),
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(16),
                                    borderSide: const BorderSide(color: Color(0xFFE8DFC8), width: 1.2),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(16),
                                    borderSide: const BorderSide(color: AppTheme.primary, width: 1.6),
                                  ),
                                ),
                                validator: (value) {
                                  if (value == null || value.trim().isEmpty) {
                                    return 'Email tidak boleh kosong';
                                  }
                                  if (!AuthProvider.isValidEmailFormat(value)) {
                                    return 'Format email tidak valid';
                                  }
                                  return null;
                                },
                              ),
                              const SizedBox(height: 18),

                              // Label Kata Sandi
                              Text(
                                'Kata Sandi',
                                style: AppTheme.plusJakartaSans(
                                  fontSize: 14,
                                  fontWeight: FontWeight.bold,
                                  color: const Color(0xFF2C221A),
                                ),
                              ),
                              const SizedBox(height: 8),

                              // Form Field Kata Sandi
                              TextFormField(
                                controller: _passwordController,
                                obscureText: _obscurePassword,
                                style: AppTheme.plusJakartaSans(
                                  fontSize: 14,
                                  color: const Color(0xFF2C221A),
                                ),
                                decoration: InputDecoration(
                                  filled: true,
                                  fillColor: const Color(0xFFF7F3EA),
                                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 15),
                                  prefixIcon: const Icon(
                                    Icons.lock_outline_rounded,
                                    color: Color(0xFF8A7D70),
                                    size: 21,
                                  ),
                                  hintText: 'Minimal 8 karakter',
                                  hintStyle: AppTheme.plusJakartaSans(
                                    color: const Color(0xFFA09486),
                                    fontSize: 13.5,
                                  ),
                                  suffixIcon: IconButton(
                                    icon: Icon(
                                      _obscurePassword
                                          ? Icons.visibility_off_outlined
                                          : Icons.visibility_outlined,
                                      color: const Color(0xFF8A7D70),
                                      size: 21,
                                    ),
                                    onPressed: () {
                                      setState(() => _obscurePassword = !_obscurePassword);
                                    },
                                  ),
                                  border: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(16),
                                    borderSide: const BorderSide(color: Color(0xFFE8DFC8), width: 1.2),
                                  ),
                                  enabledBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(16),
                                    borderSide: const BorderSide(color: Color(0xFFE8DFC8), width: 1.2),
                                  ),
                                  focusedBorder: OutlineInputBorder(
                                    borderRadius: BorderRadius.circular(16),
                                    borderSide: const BorderSide(color: AppTheme.primary, width: 1.6),
                                  ),
                                ),
                                validator: (value) {
                                  if (value == null || value.isEmpty) {
                                    return 'Kata sandi tidak boleh kosong';
                                  }
                                  if (value.length < 8) {
                                    return 'Kata sandi minimal 8 karakter';
                                  }
                                  return null;
                                },
                              ),
                              const SizedBox(height: 16),

                              // Checkbox Persetujuan Syarat & Kebijakan Privasi
                              GestureDetector(
                                onTap: () {
                                  setState(() => _agreeToTerms = !_agreeToTerms);
                                },
                                child: Row(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Container(
                                      width: 22,
                                      height: 22,
                                      margin: const EdgeInsets.only(top: 2),
                                      decoration: BoxDecoration(
                                        color: _agreeToTerms ? AppTheme.primary : Colors.transparent,
                                        borderRadius: BorderRadius.circular(6),
                                        border: Border.all(
                                          color: _agreeToTerms
                                              ? AppTheme.primary
                                              : const Color(0xFFB5A99B),
                                          width: 1.6,
                                        ),
                                      ),
                                      child: _agreeToTerms
                                          ? const Icon(
                                              Icons.check,
                                              size: 15,
                                              color: Colors.white,
                                            )
                                          : null,
                                    ),
                                    const SizedBox(width: 10),
                                    Expanded(
                                      child: Wrap(
                                        crossAxisAlignment: WrapCrossAlignment.center,
                                        children: [
                                          Text(
                                            'Saya menyetujui ',
                                            style: AppTheme.plusJakartaSans(
                                              fontSize: 13,
                                              color: const Color(0xFF4A3E34),
                                            ),
                                          ),
                                          GestureDetector(
                                            onTap: () {
                                              Navigator.push(
                                                context,
                                                MaterialPageRoute(
                                                  builder: (_) => const TermsAndPrivacyScreen(isPrivacy: false),
                                                ),
                                              );
                                            },
                                            child: Text(
                                              'Syarat Ketentuan',
                                              style: AppTheme.plusJakartaSans(
                                                fontSize: 13,
                                                fontWeight: FontWeight.bold,
                                                color: AppTheme.primary,
                                              ),
                                            ),
                                          ),
                                          Text(
                                            ' & ',
                                            style: AppTheme.plusJakartaSans(
                                              fontSize: 13,
                                              color: const Color(0xFF4A3E34),
                                            ),
                                          ),
                                          GestureDetector(
                                            onTap: () {
                                              Navigator.push(
                                                context,
                                                MaterialPageRoute(
                                                  builder: (_) => const TermsAndPrivacyScreen(isPrivacy: true),
                                                ),
                                              );
                                            },
                                            child: Text(
                                              'Kebijakan Privasi',
                                              style: AppTheme.plusJakartaSans(
                                                fontSize: 13,
                                                fontWeight: FontWeight.bold,
                                                color: AppTheme.primary,
                                              ),
                                            ),
                                          ),
                                        ],
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                              const SizedBox(height: 24),

                              // Tombol Daftar Akun dengan Gradasi Batik & Watermark
                              Container(
                                width: double.infinity,
                                height: 54,
                                decoration: BoxDecoration(
                                  borderRadius: BorderRadius.circular(28),
                                  gradient: const LinearGradient(
                                    begin: Alignment.topLeft,
                                    end: Alignment.bottomRight,
                                    colors: [
                                      Color(0xFF552A10),
                                      Color(0xFF7A431E),
                                      Color(0xFF8F5327),
                                    ],
                                  ),
                                  boxShadow: [
                                    BoxShadow(
                                      color: const Color(0xFF552A10).withValues(alpha: 0.35),
                                      blurRadius: 18,
                                      offset: const Offset(0, 8),
                                    ),
                                  ],
                                ),
                                child: Material(
                                  color: Colors.transparent,
                                  child: InkWell(
                                    borderRadius: BorderRadius.circular(28),
                                    onTap: provider.isLoading ? null : _handleRegister,
                                    child: ClipRRect(
                                      borderRadius: BorderRadius.circular(28),
                                      child: Stack(
                                        alignment: Alignment.center,
                                        children: [
                                          // Watermark Ornamen Batik
                                          Positioned(
                                            right: -10,
                                            top: -10,
                                            bottom: -10,
                                            child: Opacity(
                                              opacity: 0.16,
                                              child: Image.asset(
                                                'assets/images/bunga_1.webp',
                                                width: 90,
                                                fit: BoxFit.contain,
                                                errorBuilder: (context, error, stackTrace) =>
                                                    const SizedBox.shrink(),
                                              ),
                                            ),
                                          ),

                                          // Konten Tombol
                                          provider.isLoading
                                              ? const SizedBox(
                                                  height: 22,
                                                  width: 22,
                                                  child: CircularProgressIndicator(
                                                    color: Colors.white,
                                                    strokeWidth: 2.2,
                                                  ),
                                                )
                                              : Padding(
                                                  padding: const EdgeInsets.symmetric(horizontal: 12),
                                                  child: FittedBox(
                                                    fit: BoxFit.scaleDown,
                                                    child: Row(
                                                      mainAxisAlignment: MainAxisAlignment.center,
                                                      mainAxisSize: MainAxisSize.min,
                                                      children: [
                                                        const Icon(
                                                          Icons.person_add_rounded,
                                                          size: 20,
                                                          color: Colors.white,
                                                        ),
                                                        const SizedBox(width: 8),
                                                        Text(
                                                          'Daftar Sekarang',
                                                          style: AppTheme.plusJakartaSans(
                                                            fontSize: 16,
                                                            fontWeight: FontWeight.bold,
                                                            color: Colors.white,
                                                            letterSpacing: 0.3,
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
                                ),
                              ),
                            ],
                          ),
                        ),
                      ),
                    ),
                  ),
                ),
                    const SizedBox(height: 24),

                    // Tautan Kembali ke Login
                    Wrap(
                      alignment: WrapAlignment.center,
                      crossAxisAlignment: WrapCrossAlignment.center,
                      spacing: 2,
                      runSpacing: 4,
                      children: [
                        Text(
                          'Sudah punya akun? ',
                          style: AppTheme.plusJakartaSans(
                            fontSize: 13.5,
                            color: const Color(0xFF5C4E42),
                          ),
                        ),
                        GestureDetector(
                          onTap: () => Navigator.pop(context),
                          child: Row(
                            mainAxisSize: MainAxisSize.min,
                            children: [
                              Text(
                                'Masuk',
                                style: AppTheme.plusJakartaSans(
                                  fontSize: 13.5,
                                  fontWeight: FontWeight.bold,
                                  color: const Color(0xFF7A4B29),
                                ),
                              ),
                              const SizedBox(width: 3),
                              const Icon(
                                Icons.arrow_forward_rounded,
                                size: 14,
                                color: Color(0xFF7A4B29),
                              ),
                            ],
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),

                    // Divider Ornamen Batik Bunga Cantik
                    Row(
                      children: [
                        Expanded(
                          child: Container(
                            height: 1,
                            color: const Color(0xFF9E8E7E).withValues(alpha: 0.4),
                          ),
                        ),
                        Padding(
                          padding: const EdgeInsets.symmetric(horizontal: 10),
                          child: Image.asset(
                            'assets/images/bunga_2.webp',
                            width: 20,
                            height: 20,
                            fit: BoxFit.contain,
                          ),
                        ),
                        Expanded(
                          child: Container(
                            height: 1,
                            color: const Color(0xFF9E8E7E).withValues(alpha: 0.4),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 12),

                    // Tagline Platform Footer
                    Center(
                      child: Text(
                        'PLATFORM EDUKASI BATIK NUSANTARA',
                        style: AppTheme.plusJakartaSans(
                          fontSize: 10,
                          fontWeight: FontWeight.w700,
                          letterSpacing: 2.2,
                          color: const Color(0xFF7A6A5C),
                        ),
                      ),
                    ),
                    const SizedBox(height: 16),
                  ],
                ),
              ),
            ),
          );
        },
      ),
    ),
  ],
),
),
),
);
  }
}
