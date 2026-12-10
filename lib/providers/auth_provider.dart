import 'dart:io';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:path_provider/path_provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/database/database_helper.dart';
import '../core/services/email_service.dart';
import '../core/services/supabase_service.dart';
import '../core/utils/password_hasher.dart';
import '../models/app_models.dart';

/// Provider pengelola otentikasi akun, profil pengguna, dan pemulihan kata sandi
class AuthProvider with ChangeNotifier {
  static const String _photoPrefKey = 'profile_image_path';
  static const int maxOtpAttempts = 5;
  static const Duration otpValidDuration = Duration(minutes: 5);
  static final RegExp _emailRegex = RegExp(r'^[^\s@]+@[^\s@]+\.[^\s@]{2,}$');

  static bool isValidEmailFormat(String email) => _emailRegex.hasMatch(email.trim());

  static String _generateSecureOtp({int digits = 6}) {
    final rng = Random.secure();
    if (digits == 4) {
      return (1000 + rng.nextInt(9000)).toString();
    }
    return (100000 + rng.nextInt(900000)).toString();
  }

  @visibleForTesting
  final bool Function()? isCloudReadyOverride;
  @visibleForTesting
  final Future<void> Function()? ensureCloudReadyOverride;
  @visibleForTesting
  final Future<EmailRegistrationStatus> Function(String email)? checkEmailStatusOverride;
  @visibleForTesting
  final Future<bool> Function({
    required String name,
    required String email,
    required String passwordHash,
    required bool isVerified,
  })? cloudRegisterOverride;
  @visibleForTesting
  final Future<Map<String, dynamic>?> Function(String email)? cloudGetUserOverride;

  AuthProvider({
    this.isCloudReadyOverride,
    this.ensureCloudReadyOverride,
    this.checkEmailStatusOverride,
    this.cloudRegisterOverride,
    this.cloudGetUserOverride,
  });

  UserModel? _currentUser;
  String? _savedPhotoPath;
  bool _isLoading = false;
  String? _errorMessage;

  String? _resetTargetEmail;
  String? _resetOtpCode;
  DateTime? _resetOtpExpiresAt;

  String? _pendingRegName;
  String? _pendingRegEmail;
  String? _pendingRegPasswordHash;
  String? _regOtpCode;
  DateTime? _regOtpExpiresAt;
  int _regOtpFailedAttempts = 0;

  final Map<String, String> _inMemoryPasswordHashes = {};

  UserModel? get currentUser => _currentUser;
  String? get savedPhotoPath => _savedPhotoPath;
  bool get isLoading => _isLoading;
  String? get errorMessage => _errorMessage;

  String? get resetTargetEmail => _resetTargetEmail;
  String? get activeResetOtp => _resetOtpCode;
  bool get hasActiveResetOtp => _resetOtpCode != null;

  String? get pendingRegistrationEmail => _pendingRegEmail;
  bool get hasPendingRegistration =>
      _pendingRegEmail != null && _regOtpCode != null;
  String? get activeRegistrationOtp => _regOtpCode;

  bool _isCloudReady() =>
      isCloudReadyOverride?.call() ?? SupabaseService.instance.isReady;

  Future<void> _ensureCloudReady() =>
      ensureCloudReadyOverride?.call() ?? SupabaseService.instance.initialize();

  Future<EmailRegistrationStatus> _checkEmailStatus(String email) =>
      checkEmailStatusOverride?.call(email) ??
      SupabaseService.instance.checkEmailRegistrationStatus(email);

  Future<bool> _cloudRegister({
    required String name,
    required String email,
    required String passwordHash,
    required bool isVerified,
  }) =>
      cloudRegisterOverride?.call(
        name: name,
        email: email,
        passwordHash: passwordHash,
        isVerified: isVerified,
      ) ??
      SupabaseService.instance.registerUser(
        name: name,
        email: email,
        passwordHash: passwordHash,
        isVerified: isVerified,
      );

  Future<Map<String, dynamic>?> _cloudGetUser(String email) =>
      cloudGetUserOverride?.call(email) ??
      SupabaseService.instance.getUserByEmail(email);

  void setCurrentUser(UserModel? user) {
    _currentUser = user;
    notifyListeners();
  }

  void setLoading(bool loading) {
    _isLoading = loading;
    notifyListeners();
  }

  void setErrorMessage(String? msg) {
    _errorMessage = msg;
    notifyListeners();
  }

  /// Inisialisasi sesi login dan foto profil dari preferensi lokal / database
  Future<void> initSession({String? savedEmail}) async {
    try {
      final prefs = await SharedPreferences.getInstance();

      final isLoggedIn = prefs.getBool('is_logged_in') ?? false;
      if (isLoggedIn && savedEmail != null && savedEmail.isNotEmpty) {
        final cleanEmail = savedEmail.trim().toLowerCase();
        final safeEmail = cleanEmail.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_');

        // 1. Cek apakah ada file foto avatar permanen di direktori lokal perangkat
        if (!kIsWeb) {
          try {
            final docsDir = await getApplicationDocumentsDirectory();
            final localAvatarFile = File('${docsDir.path}/avatar_$safeEmail.jpg');
            if (localAvatarFile.existsSync()) {
              _savedPhotoPath = localAvatarFile.path;
            }
          } catch (_) {}
        }

        final dbUser = await DatabaseHelper.instance.getUserByEmail(cleanEmail);
        if (dbUser != null) {
          final loaded = UserModel.fromMap(dbUser);
          if (loaded.isVerified) {
            _currentUser = loaded;
            if (_savedPhotoPath != null) {
              _currentUser = _currentUser!.copyWith(profileImagePath: _savedPhotoPath);
            } else if (_currentUser?.profileImagePath != null && _currentUser!.profileImagePath!.isNotEmpty) {
              _savedPhotoPath = _currentUser!.profileImagePath;
            }
          }
        } else {
          // Coba ambil dari cloud Supabase jika terhubung
          await _ensureCloudReady();
          final supaUser = await _cloudGetUser(cleanEmail);
          if (supaUser != null) {
            final loaded = UserModel.fromMap(supaUser);
            if (loaded.isVerified) {
              _currentUser = loaded;
              if (_savedPhotoPath != null) {
                _currentUser = _currentUser!.copyWith(profileImagePath: _savedPhotoPath);
              } else if (_currentUser?.profileImagePath != null && _currentUser!.profileImagePath!.isNotEmpty) {
                _savedPhotoPath = _currentUser!.profileImagePath;
              }
              await DatabaseHelper.instance.insertUser(
                id: supaUser['id'] as int?,
                name: supaUser['name'] ?? '',
                email: cleanEmail,
                passwordHash: supaUser['password_hash'] ?? '',
                phone: supaUser['phone'],
                profileImagePath: _savedPhotoPath ?? supaUser['profile_image_path'],
                isVerified: loaded.isVerified,
              );
            }
          }
        }

        if (_currentUser == null) {
          await prefs.setBool('is_logged_in', false);
          await prefs.remove('logged_user_email');
          await prefs.remove('logged_user_name');
          await prefs.remove('logged_user_id');
        }

        // 2. Jika foto berupa URL cloud dan belum tersimpan di lokal HP, unduh di background
        if (!kIsWeb && _savedPhotoPath != null && _savedPhotoPath!.startsWith('http')) {
          _cacheRemoteAvatarLocally(_savedPhotoPath!, safeEmail);
        }
      } else {
        _currentUser = null;
      }

      _applySavedPhoto();
      notifyListeners();
    } catch (e) {
      debugPrint('AuthProvider initSession error: $e');
    }
  }

  /// Unduh foto avatar dari cloud ke disk lokal agar selalu bisa dibuka saat offline
  Future<void> _cacheRemoteAvatarLocally(String remoteUrl, String safeEmail) async {
    try {
      final docsDir = await getApplicationDocumentsDirectory();
      final localFile = File('${docsDir.path}/avatar_$safeEmail.jpg');
      final response = await http.get(Uri.parse(remoteUrl)).timeout(const Duration(seconds: 5));
      if (response.statusCode == 200 && response.bodyBytes.isNotEmpty) {
        await localFile.writeAsBytes(response.bodyBytes);
        _savedPhotoPath = localFile.path;
        if (_currentUser != null) {
          _currentUser = _currentUser!.copyWith(profileImagePath: localFile.path);
          await DatabaseHelper.instance.updateUserProfile(
            userId: _currentUser!.id,
            name: _currentUser!.name,
            email: _currentUser!.email,
            phone: _currentUser!.phone,
            profileImagePath: localFile.path,
          );
          notifyListeners();
        }
      }
    } catch (_) {}
  }

  void _applySavedPhoto() {
    if (_currentUser != null && _savedPhotoPath != null) {
      _currentUser = _currentUser!.copyWith(profileImagePath: _savedPhotoPath);
    }
  }

  Future<bool> login(String email, String password, {bool rememberMe = true}) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    await Future.delayed(const Duration(milliseconds: 250));

    final cleanEmail = email.trim().toLowerCase();
    final cleanPass = password.trim();

    if (!isValidEmailFormat(cleanEmail)) {
      _errorMessage = 'Format email tidak valid';
      _isLoading = false;
      notifyListeners();
      return false;
    }

    if (cleanPass.length < 8) {
      _errorMessage = 'Kata sandi minimal 8 karakter';
      _isLoading = false;
      notifyListeners();
      return false;
    }

    Map<String, dynamic>? userRecord;
    Map<String, dynamic>? supaUserRecord;

    // 1. Jika terhubung ke Cloud Supabase: Utamakan cek ke Server (Single Source of Truth)
    await _ensureCloudReady();
    if (_isCloudReady()) {
      final supaUser = await _cloudGetUser(cleanEmail);
      if (supaUser != null) {
        supaUserRecord = Map<String, dynamic>.from(supaUser);
        userRecord = supaUserRecord;
      }
    }

    // 2. Jika offline atau belum ditemukan di server: Cek ke SQLite lokal
    if (userRecord == null && !kIsWeb) {
      userRecord = await DatabaseHelper.instance.getUserByEmail(cleanEmail);
    }

    // 3. Jika user TIDAK ADA di server maupun di SQLite lokal: Tolak login!
    if (userRecord == null) {
      if (!_isCloudReady()) {
        _errorMessage = 'Tidak dapat terhubung ke server. Pastikan kamu punya koneksi internet untuk login pertama kali.';
      } else {
        _errorMessage = 'Akun belum terdaftar. Silakan registrasi terlebih dahulu.';
      }
      _isLoading = false;
      notifyListeners();
      return false;
    }

    // 4. Validasi kata sandi (mendukung scrypt maupun hash warisan SHA-256)
    var storedHash = userRecord['password_hash'] as String?;
    var isPasswordValid = storedHash != null &&
        storedHash.isNotEmpty &&
        PasswordHasher.verify(cleanPass, storedHash);
    bool syncedLocalHashToCloud = false;

    // 4b. Jika hash dari cloud sudah basi, coba hash lokal sebagai cadangan
    if (!isPasswordValid && !kIsWeb) {
      final localRecord = await DatabaseHelper.instance.getUserByEmail(cleanEmail);
      final localHash = (localRecord?['password_hash'] as String?)?.trim();
      if (localHash != null &&
          localHash.isNotEmpty &&
          PasswordHasher.verify(cleanPass, localHash)) {
        isPasswordValid = true;
        storedHash = localHash;
        syncedLocalHashToCloud = true;
      }
    }

    if (!isPasswordValid) {
      _errorMessage = 'Kata sandi salah. Silakan periksa kembali.';
      _isLoading = false;
      notifyListeners();
      return false;
    }

    // Cek status verifikasi email setelah kredensial valid agar status akun tidak bocor ke pihak tak terotorisasi.
    final isVerified = UserModel.parseIsVerified(userRecord['is_verified']);
    if (!isVerified) {
      _errorMessage = 'Email belum diverifikasi. Silakan selesaikan verifikasi email terlebih dahulu.';
      _isLoading = false;
      notifyListeners();
      return false;
    }

    // Sinkronkan hash lokal yang valid ke cloud atau simpan profil cloud terverifikasi ke SQLite lokal.
    if (syncedLocalHashToCloud) {
      await SupabaseService.instance.updateUserPassword(
        email: cleanEmail,
        passwordHash: storedHash!,
      );
    } else if (supaUserRecord != null && !kIsWeb) {
      final cloudHash = (supaUserRecord['password_hash'] as String?)?.trim() ?? '';
      if (cloudHash.isNotEmpty) {
        await DatabaseHelper.instance.insertUser(
          id: supaUserRecord['id'] as int?,
          name: supaUserRecord['name'] ?? '',
          email: cleanEmail,
          passwordHash: cloudHash,
          phone: supaUserRecord['phone'],
          profileImagePath: supaUserRecord['profile_image_path'],
          isVerified: isVerified,
        );
      }
    }

    // 5. Tingkatkan hash lama ke parameter terbaru tanpa mengubah kata sandi pengguna
    if (PasswordHasher.needsRehash(storedHash!)) {
      await _upgradePasswordHash(cleanEmail, cleanPass);
    }

    final rawName = (userRecord['name'] as String? ?? '').trim();
    final userName = rawName.isNotEmpty ? rawName : cleanEmail.split('@').first;

    final dbPhoto = userRecord['profile_image_path'] as String?;
    final userPhoto = (dbPhoto != null && dbPhoto.isNotEmpty) ? dbPhoto : _savedPhotoPath;
    if (userPhoto != null && userPhoto.isNotEmpty) {
      _savedPhotoPath = userPhoto;
    }

    _currentUser = UserModel(
      id: userRecord['id'] as int? ?? 1,
      name: userName,
      email: cleanEmail,
      phone: userRecord['phone'] as String?,
      profileImagePath: userPhoto,
      isVerified: isVerified,
      createdAt: userRecord['created_at'] as String? ?? DateTime.now().toIso8601String(),
    );

    // Sinkronkan data terbaru dari Supabase jika ada pembaruan di cloud
    _cloudGetUser(cleanEmail).then((supaUser) {
      if (supaUser != null) {
        final cloudName = supaUser['name'] as String?;
        final cloudPhoto = supaUser['profile_image_path'] as String?;
        final cloudPhone = supaUser['phone'] as String?;
        bool changed = false;
        String currentName = _currentUser?.name ?? '';
        if (cloudName != null && cloudName.trim().isNotEmpty && currentName != cloudName) {
          currentName = cloudName.trim();
          changed = true;
        }
        if (cloudPhoto != null && cloudPhoto.isNotEmpty && cloudPhoto != _savedPhotoPath) {
          _savedPhotoPath = cloudPhoto;
          changed = true;
        }
        if (cloudPhone != null && cloudPhone.isNotEmpty) {
          changed = true;
        }
        if (changed) {
          _currentUser = _currentUser?.copyWith(
            name: currentName,
            profileImagePath: _savedPhotoPath,
            phone: cloudPhone,
          );
          DatabaseHelper.instance.updateUserProfile(
            userId: _currentUser?.id ?? 1,
            name: currentName,
            email: cleanEmail,
            phone: cloudPhone,
            profileImagePath: _savedPhotoPath,
          );
          SharedPreferences.getInstance().then((p) => p.setString('logged_user_name', currentName));
          notifyListeners();
        }
      }
    }).catchError((_) {});

    _isLoading = false;
    notifyListeners();

    await _persistAuthSessionPrefs(
      userId: _currentUser?.id ?? 1,
      email: cleanEmail,
      name: userName,
      rememberMe: rememberMe,
    );

    return true;
  }

  Future<void> _persistAuthSessionPrefs({
    required int userId,
    required String email,
    required String name,
    required bool rememberMe,
  }) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setBool('has_seen_onboarding', true);
      if (rememberMe) {
        await prefs.setInt('logged_user_id', userId);
        await prefs.setBool('is_logged_in', true);
        await prefs.setString('logged_user_email', email);
        await prefs.setString('logged_user_name', name);
      } else {
        await prefs.remove('logged_user_id');
        await prefs.setBool('is_logged_in', false);
        await prefs.remove('logged_user_email');
      }
    } catch (_) {}
  }

  /// Meningkatkan hash kata sandi lama ke parameter scrypt terbaru.
  /// Dipanggil hanya setelah verifikasi kata sandi berhasil.
  Future<void> _upgradePasswordHash(String email, String plainPassword) async {
    try {
      final upgraded = PasswordHasher.hashPassword(plainPassword);
      _inMemoryPasswordHashes[email] = upgraded;
      if (!kIsWeb) {
        await DatabaseHelper.instance.updateUserPassword(email, upgraded);
      }
      await SupabaseService.instance.updateUserPassword(
        email: email,
        passwordHash: upgraded,
      );
    } catch (e) {
      debugPrint('AuthProvider _upgradePasswordHash error: $e');
    }
  }

  void clearPendingRegistration({bool notify = true}) {
    _pendingRegName = null;
    _pendingRegEmail = null;
    _pendingRegPasswordHash = null;
    _regOtpCode = null;
    _regOtpExpiresAt = null;
    _regOtpFailedAttempts = 0;
    if (notify) notifyListeners();
  }

  /// Langkah 1 registrasi produksi: validasi input, pastikan server online & email belum terdaftar, lalu kirim OTP 6-digit.
  Future<EmailSendResult> requestRegistrationOtp({
    required String name,
    required String email,
    required String password,
  }) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    final cleanName = name.trim();
    final cleanEmail = email.trim().toLowerCase();
    final cleanPass = password.trim();

    if (cleanName.length < 2) {
      _errorMessage = 'Nama lengkap minimal 2 karakter';
      _isLoading = false;
      notifyListeners();
      return const EmailSendResult(
        isSuccess: false,
        isDemoSimulated: false,
        message: 'Nama lengkap minimal 2 karakter',
      );
    }

    if (!isValidEmailFormat(cleanEmail)) {
      _errorMessage = 'Format email tidak valid';
      _isLoading = false;
      notifyListeners();
      return const EmailSendResult(
        isSuccess: false,
        isDemoSimulated: false,
        message: 'Format email tidak valid',
      );
    }

    if (cleanPass.length < 8) {
      _errorMessage = 'Kata sandi minimal 8 karakter';
      _isLoading = false;
      notifyListeners();
      return const EmailSendResult(
        isSuccess: false,
        isDemoSimulated: false,
        message: 'Kata sandi minimal 8 karakter',
      );
    }

    if (!_isCloudReady()) {
      await _ensureCloudReady();
    }
    if (!_isCloudReady()) {
      const offlineMsg = 'Pendaftaran memerlukan koneksi internet untuk verifikasi email.';
      _errorMessage = offlineMsg;
      _isLoading = false;
      notifyListeners();
      return const EmailSendResult(
        isSuccess: false,
        isDemoSimulated: false,
        message: offlineMsg,
      );
    }

    final emailStatus = await _checkEmailStatus(cleanEmail);
    if (emailStatus == EmailRegistrationStatus.alreadyRegistered) {
      const existsMsg = 'Email sudah terdaftar. Silakan masuk menggunakan akun Anda.';
      _errorMessage = existsMsg;
      _isLoading = false;
      notifyListeners();
      return const EmailSendResult(
        isSuccess: false,
        isDemoSimulated: false,
        message: existsMsg,
      );
    }
    if (emailStatus == EmailRegistrationStatus.unavailable) {
      const netMsg = 'Tidak dapat terhubung ke server. Periksa koneksi internet Anda.';
      _errorMessage = netMsg;
      _isLoading = false;
      notifyListeners();
      return const EmailSendResult(
        isSuccess: false,
        isDemoSimulated: false,
        message: netMsg,
      );
    }

    final passwordHash = PasswordHasher.hashPassword(cleanPass);
    final otp = _generateSecureOtp(digits: 6);

    final sendResult = await EmailService.sendRegistrationOtp(
      recipientEmail: cleanEmail,
      recipientName: cleanName,
      otpCode: otp,
    );

    if (!sendResult.isSuccess) {
      clearPendingRegistration(notify: false);
      _errorMessage = sendResult.message;
      _isLoading = false;
      notifyListeners();
      return sendResult;
    }

    _pendingRegName = cleanName;
    _pendingRegEmail = cleanEmail;
    _pendingRegPasswordHash = passwordHash;
    _regOtpCode = otp;
    _regOtpExpiresAt = DateTime.now().add(otpValidDuration);
    _regOtpFailedAttempts = 0;

    _isLoading = false;
    notifyListeners();
    return sendResult;
  }

  /// Mengirim ulang OTP 6-digit untuk sesi pendaftaran yang sedang tertunda.
  Future<EmailSendResult> resendRegistrationOtp() async {
    if (_pendingRegEmail == null ||
        _pendingRegName == null ||
        _pendingRegPasswordHash == null) {
      const msg = 'Sesi pendaftaran tidak ditemukan. Silakan isi formulir kembali.';
      _errorMessage = msg;
      notifyListeners();
      return const EmailSendResult(
        isSuccess: false,
        isDemoSimulated: false,
        message: msg,
      );
    }

    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    final newOtp = _generateSecureOtp(digits: 6);
    final sendResult = await EmailService.sendRegistrationOtp(
      recipientEmail: _pendingRegEmail!,
      recipientName: _pendingRegName!,
      otpCode: newOtp,
    );

    if (sendResult.isSuccess) {
      _regOtpCode = newOtp;
      _regOtpExpiresAt = DateTime.now().add(otpValidDuration);
      _regOtpFailedAttempts = 0;
    } else {
      _errorMessage = sendResult.message;
    }

    _isLoading = false;
    notifyListeners();
    return sendResult;
  }

  /// Langkah 2 registrasi produksi: verifikasi OTP 6-digit lalu simpan akun ke Supabase dan SQLite.
  Future<bool> verifyRegistrationOtpAndCreateAccount(String inputOtp) async {
    if (_pendingRegName == null ||
        _pendingRegEmail == null ||
        _pendingRegPasswordHash == null ||
        _regOtpCode == null ||
        _regOtpExpiresAt == null) {
      _errorMessage = 'Sesi verifikasi tidak ditemukan. Silakan daftar ulang.';
      notifyListeners();
      return false;
    }

    if (_regOtpFailedAttempts >= maxOtpAttempts) {
      _errorMessage = 'Terlalu banyak percobaan salah. Silakan kirim ulang kode OTP baru.';
      notifyListeners();
      return false;
    }

    if (DateTime.now().isAfter(_regOtpExpiresAt!)) {
      _errorMessage = 'Kode OTP telah kedaluwarsa. Silakan kirim ulang kode baru.';
      notifyListeners();
      return false;
    }

    if (inputOtp.trim() != _regOtpCode) {
      _regOtpFailedAttempts++;
      final remaining = maxOtpAttempts - _regOtpFailedAttempts;
      _errorMessage = remaining > 0
          ? 'Kode verifikasi salah. Sisa percobaan: $remaining kali.'
          : 'Terlalu banyak percobaan salah. Silakan kirim ulang kode OTP baru.';
      notifyListeners();
      return false;
    }

    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    if (!_isCloudReady()) {
      await _ensureCloudReady();
    }
    if (!_isCloudReady()) {
      _errorMessage = 'Tidak dapat terhubung ke server untuk menyelesaikan pendaftaran.';
      _isLoading = false;
      notifyListeners();
      return false;
    }

    final regName = _pendingRegName!;
    final regEmail = _pendingRegEmail!;
    final regHash = _pendingRegPasswordHash!;

    final cloudOk = await _cloudRegister(
      name: regName,
      email: regEmail,
      passwordHash: regHash,
      isVerified: true,
    );
    if (!cloudOk) {
      _errorMessage = 'Gagal menyimpan akun ke server. Periksa koneksi internet atau coba lagi.';
      _isLoading = false;
      notifyListeners();
      return false;
    }

    final supaUser = await _cloudGetUser(regEmail);
    final int? serverId = supaUser?['id'] as int?;
    int localId = -1;
    if (!kIsWeb) {
      localId = await DatabaseHelper.instance.insertUser(
        id: serverId,
        name: regName,
        email: regEmail,
        passwordHash: regHash,
        profileImagePath: _savedPhotoPath,
        isVerified: true,
      );
    }

    final resolvedId = serverId ??
        (localId > 0 ? localId : DateTime.now().millisecondsSinceEpoch ~/ 1000);

    _inMemoryPasswordHashes[regEmail] = regHash;
    _currentUser = UserModel(
      id: resolvedId,
      name: regName,
      email: regEmail,
      profileImagePath: _savedPhotoPath,
      isVerified: true,
      createdAt: supaUser?['created_at'] as String? ?? DateTime.now().toIso8601String(),
    );

    await _persistAuthSessionPrefs(
      userId: resolvedId,
      email: regEmail,
      name: regName,
      rememberMe: true,
    );

    clearPendingRegistration(notify: false);
    _isLoading = false;
    notifyListeners();
    return true;
  }

  /// Helper pembuatan akun langsung khusus environment testing (tidak untuk UI produksi).
  Future<bool> register(String name, String email, String password) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    await Future.delayed(const Duration(milliseconds: 250));

    final cleanName = name.trim();
    final cleanEmail = email.trim().toLowerCase();

    if (cleanName.isEmpty) {
      _errorMessage = 'Nama lengkap wajib diisi';
      _isLoading = false;
      notifyListeners();
      return false;
    }

    if (!isValidEmailFormat(cleanEmail)) {
      _errorMessage = 'Format email tidak valid';
      _isLoading = false;
      notifyListeners();
      return false;
    }

    final cleanPass = password.trim();
    if (cleanPass.length < 8) {
      _errorMessage = 'Kata sandi minimal 8 karakter';
      _isLoading = false;
      notifyListeners();
      return false;
    }

    final passwordHash = PasswordHasher.hashPassword(cleanPass);
    _inMemoryPasswordHashes[cleanEmail] = passwordHash;

    int newId = await DatabaseHelper.instance.insertUser(
      name: cleanName,
      email: cleanEmail,
      passwordHash: passwordHash,
      profileImagePath: _savedPhotoPath,
      isVerified: true,
    );
    if (newId <= 0) {
      newId = DateTime.now().millisecondsSinceEpoch ~/ 1000;
    }

    _currentUser = UserModel(
      id: newId,
      name: cleanName,
      email: cleanEmail,
      profileImagePath: _savedPhotoPath,
      isVerified: true,
      createdAt: DateTime.now().toIso8601String(),
    );

    await _persistAuthSessionPrefs(
      userId: newId,
      email: cleanEmail,
      name: cleanName,
      rememberMe: true,
    );

    _isLoading = false;
    notifyListeners();
    return true;
  }

  Future<void> logout() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove('logged_user_id');
      await prefs.setBool('is_logged_in', false);
      await prefs.remove('logged_user_email');
    } catch (_) {}
    SupabaseService.instance.clearUserIdCache();
    _currentUser = null;
    notifyListeners();
  }

  Future<EmailSendResult> requestPasswordReset(String email) async {
    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    final cleanEmail = email.trim().toLowerCase();

    if (!isValidEmailFormat(cleanEmail)) {
      _errorMessage = 'Format email tidak valid';
      _isLoading = false;
      notifyListeners();
      return const EmailSendResult(
        isSuccess: false,
        isDemoSimulated: false,
        message: 'Format email tidak valid',
      );
    }

    bool isRegistered = false;
    String recipientName = cleanEmail.split('@').first;

    final dbUser = await DatabaseHelper.instance.getUserByEmail(cleanEmail);
    if (dbUser != null) {
      isRegistered = true;
      final raw = (dbUser['name'] as String? ?? '').trim();
      if (raw.isNotEmpty) recipientName = raw;
    } else {
      await _ensureCloudReady();
      final supaUser = await _cloudGetUser(cleanEmail);
      if (supaUser != null) {
        isRegistered = true;
        final raw = (supaUser['name'] as String? ?? '').trim();
        if (raw.isNotEmpty) recipientName = raw;
      }
    }

    if (!isRegistered) {
      _errorMessage = 'Email tidak terdaftar dalam sistem';
      _isLoading = false;
      notifyListeners();
      return const EmailSendResult(
        isSuccess: false,
        isDemoSimulated: false,
        message: 'Email belum terdaftar di Kenali Batikmu',
      );
    }

    final otp = _generateSecureOtp(digits: 4);
    final result = await EmailService.sendPasswordResetOtp(
      recipientEmail: cleanEmail,
      recipientName: recipientName,
      otpCode: otp,
    );

    if (result.isSuccess) {
      _resetTargetEmail = cleanEmail;
      _resetOtpCode = otp;
      _resetOtpExpiresAt = DateTime.now().add(otpValidDuration);
    } else {
      _resetTargetEmail = null;
      _resetOtpCode = null;
      _resetOtpExpiresAt = null;
      _errorMessage = result.message;
    }

    _isLoading = false;
    notifyListeners();
    return result;
  }

  bool verifyResetOtp(String inputOtp) {
    if (_resetOtpCode == null || _resetOtpExpiresAt == null) {
      _errorMessage = 'Sesi pemulihan tidak valid. Silakan minta kode baru.';
      notifyListeners();
      return false;
    }

    if (DateTime.now().isAfter(_resetOtpExpiresAt!)) {
      _errorMessage = 'Kode OTP telah kedaluwarsa. Silakan kirim ulang.';
      notifyListeners();
      return false;
    }

    if (inputOtp.trim() != _resetOtpCode) {
      _errorMessage = 'Kode verifikasi salah. Periksa kembali kode Anda.';
      notifyListeners();
      return false;
    }

    _errorMessage = null;
    notifyListeners();
    return true;
  }

  Future<bool> finalizePasswordReset(String newPassword) async {
    if (_resetTargetEmail == null) {
      _errorMessage = 'Sesi pemulihan telah berakhir';
      notifyListeners();
      return false;
    }

    final cleanPass = newPassword.trim();
    if (cleanPass.length < 8) {
      _errorMessage = 'Kata sandi baru minimal 8 karakter';
      notifyListeners();
      return false;
    }

    _isLoading = true;
    _errorMessage = null;
    notifyListeners();

    final newHash = PasswordHasher.hashPassword(cleanPass);
    final targetEmail = _resetTargetEmail!;

    await DatabaseHelper.instance.updateUserPassword(targetEmail, newHash);
    _inMemoryPasswordHashes[targetEmail] = newHash;

    _resetTargetEmail = null;
    _resetOtpCode = null;
    _resetOtpExpiresAt = null;

    _isLoading = false;
    notifyListeners();
    return true;
  }

  Future<void> updateProfile({
    required String name,
    required String email,
    required String phone,
    required String password,
  }) async {
    final cleanName = name.trim();
    final cleanEmail = email.trim().toLowerCase();
    final cleanPhone = phone.trim();

    if (_currentUser != null) {
      _currentUser = _currentUser!.copyWith(
        name: cleanName,
        email: cleanEmail,
        phone: cleanPhone,
      );
      notifyListeners();

      await DatabaseHelper.instance.updateUserProfile(
        userId: _currentUser!.id,
        name: cleanName,
        email: cleanEmail,
        phone: cleanPhone,
        profileImagePath: _savedPhotoPath,
      );

      if (password.isNotEmpty && password.length >= 8) {
        final newHash = PasswordHasher.hashPassword(password);
        _inMemoryPasswordHashes[cleanEmail] = newHash;
        await DatabaseHelper.instance.updateUserPassword(cleanEmail, newHash);
      }

      try {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setString('logged_user_name', cleanName);
        await prefs.setString('logged_user_email', cleanEmail);
        await prefs.setString('logged_user_phone', cleanPhone);
      } catch (_) {}

      SupabaseService.instance.updateUserProfile(
        email: cleanEmail,
        name: cleanName,
        phone: cleanPhone,
        profileImagePath: _savedPhotoPath,
      ).catchError((e) {
        debugPrint('Cloud sync profile update fallback: $e');
        return false;
      });
    }
  }

  Future<bool> setProfilePhoto(String path) async {
    try {
      final userEmail = _currentUser?.email;
      String localPermanentPath = path;

      // 1. Simpan foto ke direktori permanen lokal (1 file per pengguna: menimpa yang lama)
      if (!kIsWeb && userEmail != null) {
        try {
          final docsDir = await getApplicationDocumentsDirectory();
          final safeEmail = userEmail.trim().toLowerCase().replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_');
          final permanentFile = File('${docsDir.path}/avatar_$safeEmail.jpg');
          final fileBytes = await File(path).readAsBytes();
          await permanentFile.writeAsBytes(fileBytes);
          localPermanentPath = permanentFile.path;
        } catch (e) {
          debugPrint('Gagal menyalin avatar ke direktori lokal: $e');
        }
      }

      _savedPhotoPath = localPermanentPath;
      if (_currentUser != null) {
        _currentUser = _currentUser!.copyWith(profileImagePath: localPermanentPath);
      }
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_photoPrefKey, localPermanentPath);
      notifyListeners();

      if (_currentUser != null) {
        await DatabaseHelper.instance.updateUserProfile(
          userId: _currentUser!.id,
          name: _currentUser!.name,
          email: _currentUser!.email,
          phone: _currentUser!.phone,
          profileImagePath: localPermanentPath,
        );
      }

      // 2. Upload ke Supabase Storage (menimpa file lama di cloud)
      if (userEmail != null) {
        SupabaseService.instance.uploadAvatar(
          filePath: localPermanentPath,
          email: userEmail,
        ).then((publicUrl) async {
          if (publicUrl != null) {
            await SupabaseService.instance.updateUserProfile(
              email: userEmail,
              name: _currentUser?.name ?? '',
              phone: _currentUser?.phone,
              profileImagePath: publicUrl,
            );
          }
        }).catchError((e) {
          debugPrint('Cloud sync avatar fallback: $e');
        });
      }

      return true;
    } catch (e) {
      debugPrint('setProfilePhoto error: $e');
      return false;
    }
  }

  Future<void> removeProfilePhoto() async {
    final userEmail = _currentUser?.email;
    _savedPhotoPath = null;

    // Hapus file avatar lokal jika ada
    if (!kIsWeb && userEmail != null) {
      try {
        final docsDir = await getApplicationDocumentsDirectory();
        final safeEmail = userEmail.trim().toLowerCase().replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_');
        final localFile = File('${docsDir.path}/avatar_$safeEmail.jpg');
        if (localFile.existsSync()) {
          localFile.deleteSync();
        }
      } catch (_) {}
    }

    if (_currentUser != null) {
      _currentUser = UserModel(
        id: _currentUser!.id,
        name: _currentUser!.name,
        email: _currentUser!.email,
        phone: _currentUser!.phone,
        profileImagePath: null,
        createdAt: _currentUser!.createdAt,
      );

      await DatabaseHelper.instance.updateUserProfile(
        userId: _currentUser!.id,
        name: _currentUser!.name,
        email: _currentUser!.email,
        phone: _currentUser!.phone,
        profileImagePath: null,
      );

      if (userEmail != null) {
        SupabaseService.instance.deleteAvatar(userEmail).catchError((_) => false);
        SupabaseService.instance.updateUserProfile(
          email: userEmail,
          name: _currentUser!.name,
          phone: _currentUser!.phone,
          profileImagePath: null,
        ).catchError((_) => false);
      }
    }
    final prefs = await SharedPreferences.getInstance();
    await prefs.remove(_photoPrefKey);
    notifyListeners();
  }
}
