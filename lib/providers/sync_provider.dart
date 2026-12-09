import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/database/database_helper.dart';
import '../core/services/supabase_service.dart';
import '../models/app_models.dart';

/// Provider pengelola sinkronisasi data awan (Supabase), antrean offline, dan pendengar koneksi jaringan
class SyncProvider with ChangeNotifier {
  static const String masterSyncLastAtKey = 'master_sync_last_at_ms';
  static const String masterSyncFingerprintKey = 'master_sync_fingerprint';
  static const Duration defaultMasterSyncCooldown = Duration(hours: 24);
  StreamSubscription<List<ConnectivityResult>>? _connectivitySub;
  bool _wasOffline = false;
  bool _isOffline = false;
  bool _hasInitializedConnectivity = false;
  bool _lastTransitionWasReconnect = false;
  int _connectivityTransitionCount = 0;

  bool get isOffline => _isOffline;
  bool get hasInitializedConnectivity => _hasInitializedConnectivity;
  bool get lastTransitionWasReconnect => _lastTransitionWasReconnect;
  int get connectivityTransitionCount => _connectivityTransitionCount;

  static bool _resultsAreOffline(List<ConnectivityResult> results) {
    return results.isEmpty || results.every((r) => r == ConnectivityResult.none);
  }

  /// Memeriksa status koneksi jaringan secara langsung (berguna saat pull-to-refresh).
  Future<bool> checkIsOnlineNow() async {
    try {
      final results = await Connectivity().checkConnectivity();
      final offline = _resultsAreOffline(results);
      final changed = offline != _isOffline || !_hasInitializedConnectivity;
      _hasInitializedConnectivity = true;
      if (_isOffline && !offline) {
        _lastTransitionWasReconnect = true;
        _connectivityTransitionCount++;
      } else if (!_isOffline && offline) {
        _lastTransitionWasReconnect = false;
        _connectivityTransitionCount++;
      }
      _isOffline = offline;
      _wasOffline = offline;
      if (changed) notifyListeners();
      return !offline;
    } catch (_) {
      return !_isOffline;
    }
  }

  void setupConnectivityListener(Future<void> Function() onReconnect) {
    _connectivitySub?.cancel();

    // Inisialisasi status konektivitas saat awal aplikasi berjalan
    Connectivity().checkConnectivity().then((results) {
      final offline = _resultsAreOffline(results);
      _wasOffline = offline;
      _isOffline = offline;
      _hasInitializedConnectivity = true;
      if (offline) {
        _lastTransitionWasReconnect = false;
        _connectivityTransitionCount++;
      }
      debugPrint('SyncProvider initial state: offline=$_wasOffline');
      notifyListeners();
    }).catchError((_) {});

    _connectivitySub = Connectivity().onConnectivityChanged.listen((results) async {
      final isOffline = _resultsAreOffline(results);
      final changed = isOffline != _isOffline || !_hasInitializedConnectivity;
      _hasInitializedConnectivity = true;
      _isOffline = isOffline;
      debugPrint('SyncProvider: Perubahan status jaringan (isOffline=$isOffline, wasOffline=$_wasOffline)');

      if (_wasOffline && !isOffline) {
        _wasOffline = false;
        _lastTransitionWasReconnect = true;
        _connectivityTransitionCount++;
        notifyListeners();
        debugPrint('SyncProvider: Sinyal internet aktif kembali, memicu background sync antrean offline...');
        await onReconnect();
      } else {
        if (!_wasOffline && isOffline) {
          _lastTransitionWasReconnect = false;
          _connectivityTransitionCount++;
        }
        _wasOffline = isOffline;
        if (changed) notifyListeners();
      }
    });
  }

  void disposeListener() {
    _connectivitySub?.cancel();
    _connectivitySub = null;
  }

  /// Menghasilkan fingerprint SHA-256 kanonis dari seluruh payload master Supabase
  /// untuk mendeteksi ada atau tidaknya pembaruan konten secara akurat.
  static String computeMasterDataFingerprint({
    required List<Map<String, dynamic>> motifs,
    required List<Map<String, dynamic>> modules,
    required List<Map<String, dynamic>> contents,
    required List<Map<String, dynamic>> gallery,
    required List<Map<String, dynamic>> questions,
  }) {
    Object? normalizeValue(Object? value) {
      if (value is Map) {
        final sortedKeys = value.keys.map((k) => k.toString()).toList()..sort();
        return {
          for (final k in sortedKeys) k: normalizeValue(value[k]),
        };
      }
      if (value is List) {
        return value.map(normalizeValue).toList();
      }
      return value;
    }

    List<Map<String, dynamic>> normalizeTable(List<Map<String, dynamic>> rows) {
      final copy = rows
          .map((r) => Map<String, dynamic>.from(normalizeValue(r) as Map))
          .toList();
      copy.sort((a, b) {
        final idA = a['id'];
        final idB = b['id'];
        if (idA is num && idB is num) return idA.compareTo(idB);
        return (idA?.toString() ?? '').compareTo(idB?.toString() ?? '');
      });
      return copy;
    }

    final payload = {
      'motifs': normalizeTable(motifs),
      'modules': normalizeTable(modules),
      'contents': normalizeTable(contents),
      'gallery': normalizeTable(gallery),
      'questions': normalizeTable(questions),
    };
    return sha256.convert(utf8.encode(jsonEncode(payload))).toString();
  }

  /// Mengecek apakah master sync otomatis masih berada di dalam masa jeda (cooldown).
  @visibleForTesting
  Future<bool> shouldSkipMasterSync({
    bool force = false,
    Duration cooldown = defaultMasterSyncCooldown,
  }) async {
    if (force) return false;
    try {
      final prefs = await SharedPreferences.getInstance();
      final lastAtMs = prefs.getInt(masterSyncLastAtKey);
      final fingerprint = prefs.getString(masterSyncFingerprintKey) ?? '';
      if (lastAtMs == null || fingerprint.isEmpty) return false;
      final elapsed = DateTime.now().millisecondsSinceEpoch - lastAtMs;
      return elapsed >= 0 && elapsed < cooldown.inMilliseconds;
    } catch (_) {
      return false;
    }
  }

  /// Menerapkan payload master dari Supabase ke SQLite hanya jika fingerprint berubah.
  @visibleForTesting
  Future<bool> applyMasterDataPayloadsIfChanged({
    required List<Map<String, dynamic>> cloudMotifs,
    required List<Map<String, dynamic>> cloudModules,
    required List<Map<String, dynamic>> cloudContents,
    required List<Map<String, dynamic>> cloudGallery,
    required List<Map<String, dynamic>> cloudQuestions,
    required Function(List<BatikMotifModel> motifs, List<ModuleModel> modules) onMasterDataUpdated,
    int? userId,
    String? userEmail,
  }) async {
    if (cloudMotifs.isEmpty &&
        cloudModules.isEmpty &&
        cloudContents.isEmpty &&
        cloudGallery.isEmpty &&
        cloudQuestions.isEmpty) {
      return false;
    }

    final newFingerprint = computeMasterDataFingerprint(
      motifs: cloudMotifs,
      modules: cloudModules,
      contents: cloudContents,
      gallery: cloudGallery,
      questions: cloudQuestions,
    );

    final prefs = await SharedPreferences.getInstance();
    final previousFingerprint = prefs.getString(masterSyncFingerprintKey);
    final nowMs = DateTime.now().millisecondsSinceEpoch;

    if (previousFingerprint != null && previousFingerprint == newFingerprint) {
      await prefs.setInt(masterSyncLastAtKey, nowMs);
      debugPrint(
        'SyncProvider: Master data Supabase tidak berubah (fingerprint cocok), lewati penulisan SQLite.',
      );
      return false;
    }

    if (cloudMotifs.isNotEmpty) {
      await DatabaseHelper.instance.upsertMotifs(cloudMotifs);
    }
    if (cloudModules.isNotEmpty) {
      await DatabaseHelper.instance.upsertModules(cloudModules);
    }
    if (cloudContents.isNotEmpty) {
      await DatabaseHelper.instance.moduleDao.upsertModuleContents(cloudContents);
    }
    if (cloudGallery.isNotEmpty) {
      await DatabaseHelper.instance.moduleDao.upsertModuleGalleryImages(cloudGallery);
    }
    if (cloudQuestions.isNotEmpty) {
      await DatabaseHelper.instance.quizDao.upsertQuizQuestions(cloudQuestions);
    }

    await prefs.setString(masterSyncFingerprintKey, newFingerprint);
    await prefs.setInt(masterSyncLastAtKey, nowMs);

    final updatedMotifs = await DatabaseHelper.instance.getAllMotifs();
    final updatedModules = await DatabaseHelper.instance.getAllModules(
      userId: userId,
      userEmail: userEmail,
    );

    onMasterDataUpdated(updatedMotifs, updatedModules);
    debugPrint(
      'SyncProvider: Berhasil sinkronisasi master data '
      '(${cloudMotifs.length} motif, ${cloudModules.length} modul, '
      '${cloudContents.length} materi, ${cloudGallery.length} galeri, '
      '${cloudQuestions.length} soal)',
    );
    return true;
  }

  /// Sinkronkan master data (motif, modul, materi, galeri, dan soal) dari Cloud Supabase ke SQLite lokal
  /// dengan guard 2 lapis: jeda cooldown (default 24 jam) dan SHA-256 fingerprint diff.
  Future<bool> syncMasterDataFromCloud({
    required Function(List<BatikMotifModel> motifs, List<ModuleModel> modules) onMasterDataUpdated,
    int? userId,
    String? userEmail,
    bool force = false,
    Duration cooldown = defaultMasterSyncCooldown,
  }) async {
    if (!SupabaseService.instance.isReady) return false;
    try {
      if (await shouldSkipMasterSync(force: force, cooldown: cooldown)) {
        debugPrint(
          'SyncProvider: Lewati master sync (masih dalam masa jeda ${cooldown.inHours} jam).',
        );
        return false;
      }

      // Tarik 5 tabel master secara paralel agar hemat latensi jaringan saat pengecekan delta
      final results = await Future.wait([
        SupabaseService.instance.fetchMotifs(),
        SupabaseService.instance.fetchModules(),
        SupabaseService.instance.fetchModuleContents(),
        SupabaseService.instance.fetchModuleGalleryImages(),
        SupabaseService.instance.fetchAllQuizQuestions(),
      ]);

      return await applyMasterDataPayloadsIfChanged(
        cloudMotifs: results[0],
        cloudModules: results[1],
        cloudContents: results[2],
        cloudGallery: results[3],
        cloudQuestions: results[4],
        onMasterDataUpdated: onMasterDataUpdated,
        userId: userId,
        userEmail: userEmail,
      );
    } catch (e) {
      debugPrint('SyncProvider syncMasterDataFromCloud error: $e');
      return false;
    }
  }

  /// Sinkronkan progres modul, riwayat praktikum, dan kuis dari Cloud Supabase ke SQLite lokal (Server-First)
  Future<bool> syncUserProgressFromServer({
    required UserModel currentUser,
    required Future<void> Function(String email) onReloadProgress,
    required Function(List<ScanHistoryModel> updatedHistories) onHistoriesUpdated,
  }) async {
    if (!SupabaseService.instance.isReady) return false;

    final userId = currentUser.id;
    final userEmail = currentUser.email;

    try {
      // 1. Tarik seluruh progres modul dari Supabase
      final cloudProgressList = await SupabaseService.instance.fetchUserModuleProgress(userEmail);
      if (cloudProgressList.isNotEmpty) {
        final localList = await DatabaseHelper.instance.getUserModuleProgressList(userId, userEmail: userEmail);
        final Map<int, Map<String, dynamic>> localMap = {
          for (final r in localList) r['module_id'] as int: r
        };

        for (final row in cloudProgressList) {
          final mId = row['module_id'] as int? ?? 0;
          if (mId <= 0) continue;

          final localRow = localMap[mId];
          final localH = (localRow?['history_done'] as int? ?? 0) == 1;
          final localC = (localRow?['character_done'] as int? ?? 0) == 1;
          final localG = (localRow?['gallery_done'] as int? ?? 0) == 1;
          final localQ = (localRow?['quiz_done'] as int? ?? 0) == 1;
          final localP = (localRow?['practice_done'] as int? ?? 0) == 1;
          final localQS = localRow?['quiz_score'] as int?;
          final localPS = localRow?['practice_score'] as int?;

          // Local Wins Merge: Nilai lokal yang lebih tinggi menang mutlak
          final h = localH || row['history_done'] == true;
          final c = localC || row['character_done'] == true;
          final g = localG || row['gallery_done'] == true;
          final q = localQ || row['quiz_done'] == true;
          final p = localP || row['practice_done'] == true;
          final int? qS = max(localQS ?? 0, row['quiz_score'] as int? ?? 0) > 0 ? max(localQS ?? 0, row['quiz_score'] as int? ?? 0) : null;
          final int? pS = max(localPS ?? 0, row['practice_score'] as int? ?? 0) > 0 ? max(localPS ?? 0, row['practice_score'] as int? ?? 0) : null;
          final passScore = row['passing_score'] as int? ?? 70;

          final int completedComponents = (h ? 1 : 0) +
              (c ? 1 : 0) +
              (g ? 1 : 0) +
              (q && (qS ?? 0) >= passScore ? 1 : 0) +
              (p && (pS ?? 0) >= passScore ? 1 : 0);
          final percent = (completedComponents * 20).clamp(0, 100);
          final isPass = percent >= 100;

          await DatabaseHelper.instance.upsertUserModuleProgress(
            userId: userId,
            userEmail: userEmail,
            moduleId: mId,
            progressPercent: percent,
            historyDone: h,
            characterDone: c,
            galleryDone: g,
            quizDone: q,
            practiceDone: p,
            quizScore: qS,
            practiceScore: pS,
            passingScore: passScore,
            isPassed: isPass,
            isSynced: true,
          );
        }
      }

      // 2. Tarik riwayat praktikum dari tabel scans Supabase
      final cloudPracticeScans = await SupabaseService.instance.fetchPracticeScans(userEmail);
      if (cloudPracticeScans.isNotEmpty) {
        for (final scan in cloudPracticeScans) {
          final mId = scan['module_id'] as int? ?? 1;
          final conf = (scan['confidence'] as num? ?? 0.70).toDouble();
          final passed = scan['passed'] == true;
          final imgUrl = scan['image_path'] as String?;

          await DatabaseHelper.instance.savePracticeAttempt(
            userId: userId,
            userEmail: userEmail,
            moduleId: mId,
            confidence: conf,
            passed: passed,
            imagePath: imgUrl,
            isSynced: true,
          );
        }
      }

      // 3. Muat ulang progres dan riwayat lokal
      await onReloadProgress(userEmail);
      final updatedHistories = await DatabaseHelper.instance.getScanHistories(userId, userEmail: userEmail);
      if (updatedHistories.isNotEmpty) {
        onHistoriesUpdated(updatedHistories);
      }

      debugPrint('SyncProvider: Progres pengguna ($userEmail) berhasil disinkronkan dari Cloud');
      return true;
    } catch (e) {
      debugPrint('SyncProvider syncUserProgressFromServer error: $e');
      return false;
    }
  }

  /// Memproses antrean sinkronisasi riwayat pindaian dan kuis offline ke Cloud Supabase
  Future<int> processOfflineQueue({required UserModel currentUser}) async {
    if (!SupabaseService.instance.isReady) return 0;

    final userId = currentUser.id;
    final userEmail = currentUser.email;
    int syncedCount = 0;

    try {
      // 1. Sinkronkan riwayat kuis teori yang belum tersinkronkan
      final pendingQuizzes = await DatabaseHelper.instance.getUnsyncedQuizAttempts(userId, userEmail: userEmail);
      for (var q in pendingQuizzes) {
        final success = await SupabaseService.instance.saveQuizAttempt(
          userEmail: userEmail,
          moduleId: q['module_id'] as int,
          score: q['score'] as int,
          passed: (q['passed'] as int) == 1,
        );
        if (success) {
          await DatabaseHelper.instance.markQuizAttemptSynced(q['id'] as int);
          syncedCount++;
        }
      }

      // 2. Sinkronkan riwayat pindaian/praktikum yang belum tersinkronkan
      final pendingScans = await DatabaseHelper.instance.getUnsyncedScans(userId, userEmail: userEmail);
      for (var s in pendingScans) {
        final success = await SupabaseService.instance.savePracticeScan(
          userEmail: userEmail,
          moduleId: s['module_id'] as int? ?? 1,
          confidence: (s['confidence'] as num? ?? 0.0).toDouble(),
          passed: (s['passed'] as int? ?? 0) == 1,
          imageUrl: s['image_path'] as String?,
        );
        if (success) {
          await DatabaseHelper.instance.markScanSynced(s['id'] as int);
          syncedCount++;
        }
      }

      // 3. Sinkronkan progres modul yang belum tersinkronkan
      final pendingProgress = await DatabaseHelper.instance.getUnsyncedUserModuleProgress(userId, userEmail: userEmail);
      for (var p in pendingProgress) {
        final success = await SupabaseService.instance.syncUserModuleProgress(
          userEmail: userEmail,
          moduleId: p['module_id'] as int,
          progressPercent: p['progress_percent'] as int,
          historyDone: (p['history_done'] as int) == 1,
          characterDone: (p['character_done'] as int) == 1,
          galleryDone: (p['gallery_done'] as int) == 1,
          quizDone: (p['quiz_done'] as int) == 1,
          practiceDone: (p['practice_done'] as int) == 1,
          quizScore: p['quiz_score'] as int?,
          practiceScore: p['practice_score'] as int?,
          passingScore: p['passing_score'] as int? ?? 70,
          isPassed: (p['is_passed'] as int? ?? 0) == 1,
        );
        if (success) {
          final progressUserId = p['user_id'] as int? ?? userId;
          await DatabaseHelper.instance.markUserModuleProgressSynced(
            progressUserId,
            p['module_id'] as int,
            userEmail: userEmail,
          );
          syncedCount++;
        }
      }

      if (syncedCount > 0) {
        debugPrint('SyncProvider: Berhasil memproses $syncedCount rekaman antrean offline ke Supabase');
      }
    } catch (e) {
      debugPrint('SyncProvider processOfflineQueue error: $e');
    }

    return syncedCount;
  }
}
