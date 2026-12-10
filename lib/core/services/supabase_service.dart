import 'dart:io';
import 'package:flutter/foundation.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import '../config/supabase_config.dart';
import '../utils/webp_converter.dart';

enum EmailRegistrationStatus {
  available,
  alreadyRegistered,
  unavailable,
}

/// Layanan integrasi Cloud Supabase
/// Menangani sinkronisasi data pengguna, modul, dan kuis secara non-blocking
class SupabaseService {
  static final SupabaseService instance = SupabaseService._internal();
  SupabaseService._internal();

  bool _isInitialized = false;
  Future<void>? _initFuture;
  final Map<String, int> _cachedUserIds = {};
  bool get isReady => _isInitialized && SupabaseConfig.isConfigured;

  SupabaseClient? get client => isReady ? Supabase.instance.client : null;

  void clearUserIdCache() => _cachedUserIds.clear();

  Future<int?> _resolveUserId(String userEmail) async {
    final clean = userEmail.trim().toLowerCase();
    final cached = _cachedUserIds[clean];
    if (cached != null) return cached;
    final supaUser = await getUserByEmail(clean);
    final id = supaUser?['id'] as int?;
    if (id != null) _cachedUserIds[clean] = id;
    return id;
  }

  /// Inisialisasi Supabase saat bootstrap aplikasi (idempoten dan non-blocking aman).
  Future<void> initialize() {
    if (_isInitialized) return Future.value();
    _initFuture ??= _runInitialize().whenComplete(() => _initFuture = null);
    return _initFuture!;
  }

  Future<void> _runInitialize() async {
    if (!SupabaseConfig.isConfigured) {
      debugPrint('Supabase info: Anon key belum dikonfigurasi. Berjalan dalam mode SQLite lokal.');
      return;
    }

    // Jika singleton Supabase sudah sempat terinisialisasi (misal setelah timeout awal), pakai langsung
    try {
      Supabase.instance.client;
      _isInitialized = true;
      return;
    } catch (_) {}

    try {
      await Supabase.initialize(
        url: SupabaseConfig.url,
        // ignore: deprecated_member_use
        anonKey: SupabaseConfig.anonKey,
      ).timeout(const Duration(seconds: 4));
      _isInitialized = true;
      debugPrint('Supabase info: Berhasil terhubung ke cloud Supabase (${SupabaseConfig.url})');
    } catch (e) {
      _isInitialized = false;
      debugPrint('Supabase init warning: Gagal inisialisasi cloud Supabase: $e. Fallback ke SQLite lokal.');
    }
  }

  /// Memeriksa ketersediaan email di server Supabase sambil membedakan
  /// antara email belum terdaftar vs kegagalan jaringan.
  Future<EmailRegistrationStatus> checkEmailRegistrationStatus(String email) async {
    if (!isReady || client == null) return EmailRegistrationStatus.unavailable;
    try {
      final res = await client!
          .from('users')
          .select('id')
          .eq('email', email.trim().toLowerCase())
          .maybeSingle()
          .timeout(const Duration(seconds: 8));
      return res != null
          ? EmailRegistrationStatus.alreadyRegistered
          : EmailRegistrationStatus.available;
    } catch (e) {
      debugPrint('Supabase checkEmailRegistrationStatus error: $e');
      return EmailRegistrationStatus.unavailable;
    }
  }

  /// Sinkronisasi akun baru ke tabel users Supabase
  Future<bool> registerUser({
    required String name,
    required String email,
    required String passwordHash,
    String? phone,
    bool isVerified = true,
  }) async {
    if (!isReady || client == null) return false;
    try {
      final now = DateTime.now().toIso8601String();
      await client!.from('users').insert({
        'name': name.trim(),
        'email': email.trim().toLowerCase(),
        'phone': phone?.trim(),
        'password_hash': passwordHash,
        'is_verified': isVerified,
        'created_at': now,
        'updated_at': now,
      });
      debugPrint('Supabase sync: Akun $email berhasil didaftarkan ke cloud Supabase');
      return true;
    } catch (e) {
      debugPrint('Supabase register error: $e');
      return false;
    }
  }

  /// Ambil data pengguna dari Supabase berdasarkan email
  Future<Map<String, dynamic>?> getUserByEmail(String email) async {
    if (!isReady || client == null) return null;
    try {
      final clean = email.trim().toLowerCase();
      final res = await client!
          .from('users')
          .select()
          .eq('email', clean)
          .maybeSingle();
      if (res != null && res['id'] is int) {
        _cachedUserIds[clean] = res['id'] as int;
      }
      return res;
    } catch (e) {
      debugPrint('Supabase getUserByEmail error: $e');
      return null;
    }
  }

  /// Ambil seluruh daftar motif batik dari Cloud Supabase
  Future<List<Map<String, dynamic>>> fetchMotifs() async {
    if (!isReady || client == null) return [];
    try {
      final res = await client!
          .from('batik_motifs')
          .select()
          .order('id', ascending: true);
      return List<Map<String, dynamic>>.from(res);
    } catch (e) {
      debugPrint('Supabase fetchMotifs error: $e');
      return [];
    }
  }

  /// Ambil seluruh daftar modul pembelajaran dari Cloud Supabase
  Future<List<Map<String, dynamic>>> fetchModules() async {
    if (!isReady || client == null) return [];
    try {
      final res = await client!
          .from('modules')
          .select()
          .order('order_no', ascending: true);
      return List<Map<String, dynamic>>.from(res);
    } catch (e) {
      debugPrint('Supabase fetchModules error: $e');
      return [];
    }
  }

  /// Ambil seluruh materi konten pilar dari Cloud Supabase
  Future<List<Map<String, dynamic>>> fetchModuleContents() async {
    if (!isReady || client == null) return [];
    try {
      final res = await client!
          .from('module_contents')
          .select()
          .order('id', ascending: true);
      return List<Map<String, dynamic>>.from(res);
    } catch (e) {
      debugPrint('Supabase fetchModuleContents error: $e');
      return [];
    }
  }

  /// Ambil seluruh daftar galeri foto modul dari Cloud Supabase
  Future<List<Map<String, dynamic>>> fetchModuleGalleryImages() async {
    if (!isReady || client == null) return [];
    try {
      final res = await client!
          .from('module_gallery_images')
          .select()
          .order('id', ascending: true);
      return List<Map<String, dynamic>>.from(res);
    } catch (e) {
      debugPrint('Supabase fetchModuleGalleryImages error: $e');
      return [];
    }
  }

  /// Menyinkronkan hash kata sandi (setelah upgrade format) ke Supabase
  Future<bool> updateUserPassword({
    required String email,
    required String passwordHash,
  }) async {
    if (!isReady || client == null) return false;
    try {
      await client!
          .from('users')
          .update({
            'password_hash': passwordHash,
            'updated_at': DateTime.now().toIso8601String(),
          })
          .eq('email', email.trim().toLowerCase());
      debugPrint('Supabase sync: Hash sandi $email diperbarui');
      return true;
    } catch (e) {
      debugPrint('Supabase updateUserPassword error: $e');
      return false;
    }
  }

  /// Perbarui profil pengguna di Supabase
  Future<bool> updateUserProfile({
    required String email,
    required String name,
    String? phone,
    String? profileImagePath,
  }) async {
    if (!isReady || client == null) return false;
    try {
      final now = DateTime.now().toIso8601String();
      final data = <String, dynamic>{
        'name': name.trim(),
        'updated_at': now,
      };
      if (phone != null) data['phone'] = phone.trim();
      if (profileImagePath != null) data['profile_image_path'] = profileImagePath;

      await client!
          .from('users')
          .update(data)
          .eq('email', email.trim().toLowerCase());
      debugPrint('Supabase sync: Profil $email berhasil diperbarui di cloud');
      return true;
    } catch (e) {
      debugPrint('Supabase updateUserProfile error: $e');
      return false;
    }
  }

  /// Upload foto profil ke bucket 'avatars' di Supabase Storage
  /// Upload foto profil ke bucket 'avatars' di Supabase Storage (1 foto per pengguna: menimpa yang lama)
  Future<String?> uploadAvatar({
    required String filePath,
    required String email,
  }) async {
    if (!isReady || client == null) return null;
    try {
      final file = File(filePath);
      if (!file.existsSync()) return null;

      final ext = filePath.split('.').last.toLowerCase();
      final cleanEmail = email.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_');
      final fileName = 'avatar_$cleanEmail.jpg';

      // Bersihkan avatar lama dengan berbagai ekstensi agar storage bersih (1 foto per user)
      try {
        await client!.storage.from('avatars').remove([
          'avatar_$cleanEmail.jpg',
          'avatar_$cleanEmail.png',
          'avatar_$cleanEmail.jpeg',
        ]);
      } catch (_) {}

      final fileBytes = await file.readAsBytes();
      await client!.storage.from('avatars').uploadBinary(
        fileName,
        fileBytes,
        fileOptions: FileOptions(
          contentType: ext == 'png' ? 'image/png' : 'image/jpeg',
          upsert: true,
        ),
      );

      final publicUrl = client!.storage.from('avatars').getPublicUrl(fileName);
      debugPrint('Supabase Storage: Foto profil berhasil diupload & ditimpa: $publicUrl');
      return publicUrl;
    } catch (e) {
      debugPrint('Supabase uploadAvatar error: $e');
      return null;
    }
  }

  /// Hapus foto profil dari bucket 'avatars' di Supabase Storage
  Future<bool> deleteAvatar(String email) async {
    if (!isReady || client == null) return false;
    try {
      final cleanEmail = email.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_');
      await client!.storage.from('avatars').remove([
        'avatar_$cleanEmail.jpg',
        'avatar_$cleanEmail.png',
        'avatar_$cleanEmail.jpeg',
      ]);
      return true;
    } catch (e) {
      debugPrint('Supabase deleteAvatar error: $e');
      return false;
    }
  }

  /// Upload foto pengerjaan praktikum ke bucket 'practices' di Supabase Storage (1 foto per modul per pengguna)
  Future<String?> uploadPracticeImage({
    required String filePath,
    required String email,
    required int moduleId,
  }) async {
    if (!isReady || client == null) return null;
    try {
      final file = File(filePath);
      if (!file.existsSync()) return null;

      final rawBytes = await file.readAsBytes();
      final converted = await WebpConverter.convertToWebp(rawBytes);
      final cleanEmail = email.replaceAll(RegExp(r'[^a-zA-Z0-9]'), '_');
      final fileName = 'practice_${cleanEmail}_mod$moduleId.${converted.extension}';

      // Bersihkan pindaian praktikum lama untuk modul ini agar hemat storage (1 per modul)
      try {
        await client!.storage.from('practices').remove([
          'practice_${cleanEmail}_mod$moduleId.webp',
          'practice_${cleanEmail}_mod$moduleId.jpg',
          'practice_${cleanEmail}_mod$moduleId.png',
          'practice_${cleanEmail}_mod$moduleId.jpeg',
        ]);
      } catch (_) {}

      await client!.storage.from('practices').uploadBinary(
        fileName,
        converted.bytes,
        fileOptions: FileOptions(
          contentType: converted.mimeType,
          upsert: true,
        ),
      );

      final baseUrl = client!.storage.from('practices').getPublicUrl(fileName);
      final publicUrl = '$baseUrl?v=${DateTime.now().millisecondsSinceEpoch}';
      debugPrint('Supabase Storage: Foto praktikum modul $moduleId berhasil dikonversi (${converted.extension}) & diupload: $publicUrl');
      return publicUrl;
    } catch (e) {
      debugPrint('Supabase uploadPracticeImage error: $e');
      return null;
    }
  }

  /// Simpan riwayat kuis teori ke tabel quiz_attempts di Supabase
  Future<bool> saveQuizAttempt({
    required String userEmail,
    required int moduleId,
    required int score,
    required bool passed,
  }) async {
    if (!isReady || client == null) return false;
    try {
      final userId = await _resolveUserId(userEmail);
      if (userId == null) return false;

      await client!.from('quiz_attempts').insert({
        'user_id': userId,
        'module_id': moduleId,
        'score': score,
        'passed': passed,
        'attempted_at': DateTime.now().toIso8601String(),
      });
      debugPrint('Supabase sync: Kuis teori modul $moduleId berhasil disimpan ke cloud');
      return true;
    } catch (e) {
      debugPrint('Supabase saveQuizAttempt error: $e');
      return false;
    }
  }

  /// Simpan hasil praktikum kuis ke tabel scans di Supabase (1 rekaman per modul: menimpa yang lama)
  Future<bool> savePracticeScan({
    required String userEmail,
    required int moduleId,
    required double confidence,
    required bool passed,
    String? imageUrl,
  }) async {
    if (!isReady || client == null) return false;
    try {
      final userId = await _resolveUserId(userEmail);
      if (userId == null) return false;

      // Hapus scan praktikum lama untuk modul ini di Supabase agar hemat storage (1 per modul)
      try {
        await client!
            .from('scans')
            .delete()
            .eq('user_id', userId)
            .eq('module_id', moduleId)
            .eq('scan_type', 'kuismu');
      } catch (e) {
        debugPrint('Supabase notice: Timpa scan praktikum lama modul $moduleId: $e');
      }

      await client!.from('scans').insert({
        'user_id': userId,
        'scan_type': 'kuismu',
        'module_id': moduleId,
        'image_path': imageUrl,
        'confidence': confidence,
        'fit_score': confidence,
        'passed': passed,
        'inference_time_ms': 120,
        'created_at': DateTime.now().toIso8601String(),
      });
      debugPrint('Supabase sync: Praktikum modul $moduleId berhasil ditimpa/disimpan ke cloud (1 rekaman per modul)');
      return true;
    } catch (e) {
      debugPrint('Supabase savePracticeScan error: $e');
      return false;
    }
  }

  /// Sinkronkan status dan progres modul pengguna ke tabel user_module_progress di Supabase
  Future<bool> syncUserModuleProgress({
    required String userEmail,
    required int moduleId,
    required int progressPercent,
    required bool historyDone,
    required bool characterDone,
    required bool galleryDone,
    required bool quizDone,
    required bool practiceDone,
    int? quizScore,
    int? practiceScore,
    int passingScore = 70,
    bool isPassed = false,
  }) async {
    if (!isReady || client == null) return false;
    try {
      final userId = await _resolveUserId(userEmail);
      if (userId == null) return false;
      final now = DateTime.now().toIso8601String();
      final status = progressPercent >= 100
          ? 'completed'
          : (progressPercent > 0 ? 'in_progress' : 'not_started');

      await client!.from('user_module_progress').upsert(
        {
          'user_id': userId,
          'module_id': moduleId,
          'status': status,
          'progress_percent': progressPercent,
          'history_done': historyDone,
          'character_done': characterDone,
          'gallery_done': galleryDone,
          'quiz_done': quizDone,
          'practice_done': practiceDone,
          'quiz_score': quizScore,
          'practice_score': practiceScore,
          'passing_score': passingScore,
          'is_passed': isPassed,
          'completed_at': progressPercent >= 100 ? now : null,
          'last_accessed_at': now,
        },
        onConflict: 'user_id,module_id',
      );
      debugPrint('Supabase sync: Progres modul $moduleId ($progressPercent%) berhasil disinkronkan ke cloud');
      return true;
    } catch (e) {
      debugPrint('Supabase syncUserModuleProgress error: $e');
      return false;
    }
  }

  /// Tarik data progres seluruh modul milik user dari Cloud Supabase (Server-First Pull)
  Future<List<Map<String, dynamic>>> fetchUserModuleProgress(String userEmail) async {
    if (!isReady || client == null) return [];
    try {
      final userId = await _resolveUserId(userEmail);
      if (userId == null) return [];

      final res = await client!
          .from('user_module_progress')
          .select()
          .eq('user_id', userId)
          .order('module_id', ascending: true);
      return List<Map<String, dynamic>>.from(res);
    } catch (e) {
      debugPrint('Supabase fetchUserModuleProgress error: $e');
      return [];
    }
  }

  /// Tarik riwayat percobaan kuis teori milik user dari Cloud Supabase
  Future<List<Map<String, dynamic>>> fetchQuizAttempts(String userEmail) async {
    if (!isReady || client == null) return [];
    try {
      final userId = await _resolveUserId(userEmail);
      if (userId == null) return [];

      final res = await client!
          .from('quiz_attempts')
          .select()
          .eq('user_id', userId)
          .order('id', ascending: false);
      return List<Map<String, dynamic>>.from(res);
    } catch (e) {
      debugPrint('Supabase fetchQuizAttempts error: $e');
      return [];
    }
  }

  /// Tarik bank soal kuis teori untuk satu modul dari Cloud Supabase
  Future<List<Map<String, dynamic>>> fetchQuizQuestions(int moduleId) async {
    if (!isReady || client == null) return [];
    try {
      final res = await client!
          .from('quiz_questions')
          .select()
          .eq('module_id', moduleId)
          .order('id', ascending: true);
      return List<Map<String, dynamic>>.from(res);
    } catch (e) {
      debugPrint('Supabase fetchQuizQuestions error: $e');
      return [];
    }
  }

  /// Tarik seluruh bank soal kuis teori dari Cloud Supabase untuk sinkronisasi master data
  Future<List<Map<String, dynamic>>> fetchAllQuizQuestions() async {
    if (!isReady || client == null) return [];
    try {
      final res = await client!
          .from('quiz_questions')
          .select()
          .order('id', ascending: true)
          .range(0, 1999);
      return List<Map<String, dynamic>>.from(res);
    } catch (e) {
      debugPrint('Supabase fetchAllQuizQuestions error: $e');
      return [];
    }
  }

  /// Tarik riwayat pindaian kuis praktikum milik user dari Cloud Supabase
  Future<List<Map<String, dynamic>>> fetchPracticeScans(String userEmail) async {
    if (!isReady || client == null) return [];
    try {
      final userId = await _resolveUserId(userEmail);
      if (userId == null) return [];

      final res = await client!
          .from('scans')
          .select()
          .eq('user_id', userId)
          .eq('scan_type', 'kuismu')
          .order('id', ascending: false);
      return List<Map<String, dynamic>>.from(res);
    } catch (e) {
      debugPrint('Supabase fetchPracticeScans error: $e');
      return [];
    }
  }
}
