import 'dart:async';
import 'dart:math';
import 'package:flutter/foundation.dart';
import 'package:shared_preferences/shared_preferences.dart';
import '../core/database/database_helper.dart';
import '../core/services/email_service.dart';
import '../core/services/supabase_service.dart';
import '../models/app_models.dart';
import 'auth_provider.dart';
import 'module_provider.dart';
import 'quiz_provider.dart';
import 'sync_provider.dart';
import 'theme_provider.dart';

/// AppProvider bertindak sebagai Master Orchestrator dan Central Facade
/// untuk seluruh domain state aplikasi (Auth, Module, Quiz, Sync, Theme).
/// Mempertahankan 100% kompatibilitas backward bagi seluruh widget layar dan test suite.
class AppProvider with ChangeNotifier {
  // Domain Providers Terisolasi
  late final AuthProvider authProvider;
  late final ModuleProvider moduleProvider;
  late final QuizProvider quizProvider;
  late final SyncProvider syncProvider;
  late final ThemeProvider themeProvider;

  // Delegasi Getters Auth
  UserModel? get currentUser => authProvider.currentUser;
  bool get isLoading => authProvider.isLoading;
  String? get errorMessage => authProvider.errorMessage;
  String? get resetTargetEmail => authProvider.resetTargetEmail;
  @visibleForTesting
  String? get activeResetOtp => authProvider.activeResetOtp;
  @visibleForTesting
  bool get hasActiveResetOtp => authProvider.hasActiveResetOtp;
  String? get pendingRegistrationEmail => authProvider.pendingRegistrationEmail;
  bool get hasPendingRegistration => authProvider.hasPendingRegistration;
  @visibleForTesting
  String? get activeRegistrationOtp => authProvider.activeRegistrationOtp;

  // Delegasi Getters Modul & Kurikulum
  List<ModuleModel> get modules => moduleProvider.modules;
  List<BatikMotifModel> get motifs => moduleProvider.motifs;
  int get completedModulesCount => moduleProvider.completedModulesCount;
  int get totalModulesCount => moduleProvider.totalModulesCount;
  int get overallProgressPercent => moduleProvider.overallProgressPercent;

  // Delegasi Getters Kuis & Pindaian
  List<ScanHistoryModel> get scanHistories => quizProvider.scanHistories;
  int get scannedMotifsCount => quizProvider.scannedMotifsCount;

  // Delegasi Getter Tema & Konektivitas
  bool get isDarkMode => themeProvider.isDarkMode;
  bool get isOffline => syncProvider.isOffline;
  bool get hasCheckedConnectivity => syncProvider.hasInitializedConnectivity;

  Future<void>? _initFuture;
  Future<void>? _syncFuture;

  AppProvider({
    bool initialIsLoggedIn = false,
    String? initialEmail,
    @visibleForTesting AuthProvider? authProviderOverride,
  }) {
    themeProvider = ThemeProvider();
    authProvider = authProviderOverride ?? AuthProvider();
    moduleProvider = ModuleProvider();
    quizProvider = QuizProvider();
    syncProvider = SyncProvider();

    // Teruskan notifikasi dari setiap sub-provider agar widget yang watch AppProvider ter-update otomatis
    themeProvider.addListener(notifyListeners);
    authProvider.addListener(notifyListeners);
    moduleProvider.addListener(notifyListeners);
    quizProvider.addListener(notifyListeners);
    syncProvider.addListener(notifyListeners);

    initApp(savedEmail: initialEmail);
  }

  @override
  void dispose() {
    syncProvider.disposeListener();
    themeProvider.removeListener(notifyListeners);
    authProvider.removeListener(notifyListeners);
    moduleProvider.removeListener(notifyListeners);
    quizProvider.removeListener(notifyListeners);
    syncProvider.removeListener(notifyListeners);
    super.dispose();
  }

  void toggleDarkMode(bool value) => themeProvider.toggleDarkMode(value);

  /// Inisialisasi terpadu seluruh state aplikasi
  Future<void> initApp({String? savedEmail}) {
    _initFuture ??= _runInitApp(savedEmail: savedEmail).whenComplete(() {
      _initFuture = null;
    });
    return _initFuture!;
  }

  Future<void> _runInitApp({String? savedEmail}) async {
    try {
      String? emailToLoad = savedEmail;
      if (emailToLoad == null) {
        final prefs = await SharedPreferences.getInstance();
        final isLoggedIn = prefs.getBool('is_logged_in') ?? false;
        if (isLoggedIn) {
          emailToLoad = prefs.getString('logged_user_email');
        }
      }

      await authProvider.initSession(savedEmail: emailToLoad);

      final user = authProvider.currentUser;
      await moduleProvider.loadMasterData(
        userId: user?.id,
        userEmail: user?.email,
      );

      if (user != null) {
        await Future.wait([
          moduleProvider.loadUserModuleProgress(user.email, userId: user.id),
          quizProvider.loadScanHistories(user.id, userEmail: user.email),
        ]);
      } else {
        moduleProvider.resetModuleProgressInMemory();
      }
    } catch (e) {
      debugPrint('AppProvider _runInitApp error: $e');
    } finally {
      notifyListeners();
      _syncBackground();
      syncProvider.setupConnectivityListener(
        () => _onReconnect(),
        reconnectDebounce: const Duration(milliseconds: 500),
      );
    }
  }

  /// Saat perangkat pulih dari offline ke online, cukup unggah antrean progres/kuis dari HP ke server
  /// tanpa menarik ulang 900+ baris master data maupun mereload seluruh tree UI agar tetap bebas lag.
  Future<void> _onReconnect() async {
    if (currentUser == null) return;
    if (_syncFuture != null) {
      await _syncFuture;
    }
    _syncFuture = _runReconnectPush().whenComplete(() {
      _syncFuture = null;
    });
    return _syncFuture!;
  }

  Future<void> _runReconnectPush() async {
    try {
      await SupabaseService.instance.initialize();
      await processOfflineQueue();
    } catch (e) {
      debugPrint('AppProvider _runReconnectPush error: $e');
    }
  }

  Future<void> _syncBackground({bool forceMasterSync = false}) async {
    if (_syncFuture != null) {
      await _syncFuture;
      if (!forceMasterSync) return;
    }
    _syncFuture = _runSyncBackground(forceMasterSync: forceMasterSync).whenComplete(() {
      _syncFuture = null;
    });
    return _syncFuture!;
  }

  Future<void> _runSyncBackground({bool forceMasterSync = false}) async {
    try {
      await SupabaseService.instance.initialize();
      // 1. Unggah antrean offline terlebih dahulu ke Supabase
      await processOfflineQueue();
      // 2. Sinkronkan master data dari cloud (dengan guard jeda 24 jam & fingerprint diff)
      await syncMasterDataFromCloud(force: forceMasterSync);
      // 3. Tarik dan merge progres pengguna dari cloud
      if (currentUser != null) {
        await syncUserProgressFromServer();
      }
    } catch (e) {
      debugPrint('AppProvider _runSyncBackground error: $e');
    }
  }

  // ─────────────────────────────────────────────────────────────────────────
  // DELEGASI OPERASI AUTENTIKASI (AUTH)
  // ─────────────────────────────────────────────────────────────────────────

  Future<bool> login(String email, String password, {bool rememberMe = true}) async {
    final success = await authProvider.login(email, password, rememberMe: rememberMe);
    if (success && currentUser != null) {
      final user = currentUser!;
      await moduleProvider.loadUserModuleProgress(user.email, userId: user.id);
      await quizProvider.loadScanHistories(user.id, userEmail: user.email);
      await syncUserProgressFromServer();
      processOfflineQueue();
      notifyListeners();
    }
    return success;
  }

  Future<EmailSendResult> requestRegistrationOtp({
    required String name,
    required String email,
    required String password,
  }) =>
      authProvider.requestRegistrationOtp(
        name: name,
        email: email,
        password: password,
      );

  Future<EmailSendResult> resendRegistrationOtp() =>
      authProvider.resendRegistrationOtp();

  Future<bool> verifyRegistrationOtpAndCreateAccount(String inputOtp) async {
    final success = await authProvider.verifyRegistrationOtpAndCreateAccount(inputOtp);
    if (success && currentUser != null) {
      moduleProvider.resetModuleProgressInMemory();
      await moduleProvider.loadUserModuleProgress(
        currentUser!.email,
        userId: currentUser!.id,
      );
      quizProvider.clearHistories();
      notifyListeners();
    }
    return success;
  }

  void clearPendingRegistration() => authProvider.clearPendingRegistration();

  @visibleForTesting
  Future<bool> register(String name, String email, String password) async {
    final success = await authProvider.register(name, email, password);
    if (success) {
      moduleProvider.resetModuleProgressInMemory();
      quizProvider.clearHistories();
      notifyListeners();
    }
    return success;
  }

  Future<void> logout() async {
    await authProvider.logout();
    moduleProvider.resetModuleProgressInMemory();
    quizProvider.clearHistories();
    notifyListeners();
  }

  Future<EmailSendResult> requestPasswordReset(String email) =>
      authProvider.requestPasswordReset(email);

  bool verifyResetOtp(String inputOtp) =>
      authProvider.verifyResetOtp(inputOtp);

  Future<bool> finalizePasswordReset(String newPassword) =>
      authProvider.finalizePasswordReset(newPassword);

  Future<void> updateProfile({
    required String name,
    required String email,
    required String phone,
    required String password,
  }) =>
      authProvider.updateProfile(
        name: name,
        email: email,
        phone: phone,
        password: password,
      );

  Future<bool> setProfilePhoto(String path) =>
      authProvider.setProfilePhoto(path);

  Future<void> removeProfilePhoto() =>
      authProvider.removeProfilePhoto();

  // ─────────────────────────────────────────────────────────────────────────
  // DELEGASI OPERASI MODUL & PILAR
  // ─────────────────────────────────────────────────────────────────────────

  Future<void> updatePillarProgress(int moduleId, String pillar) =>
      updatePillarsProgress(moduleId, [pillar]);

  Future<void> updatePillarsProgress(int moduleId, List<String> pillars) async {
    final userId = currentUser?.id ?? 1;
    final userEmail = currentUser?.email;
    await moduleProvider.updatePillarsProgress(
      moduleId,
      pillars,
      userId: userId,
      userEmail: userEmail,
    );
  }

  // ─────────────────────────────────────────────────────────────────────────
  // DELEGASI OPERASI KUIS & PRAKTIKUM
  // ─────────────────────────────────────────────────────────────────────────

  Future<void> saveQuizResult(int moduleId, int score, bool passed) async {
    final userId = currentUser?.id ?? 1;
    final userEmail = currentUser?.email;
    final index = modules.indexWhere((m) => m.id == moduleId);
    final module = index != -1 ? modules[index] : null;

    await quizProvider.saveQuizResult(
      moduleId: moduleId,
      score: score,
      passed: passed,
      userId: userId,
      userEmail: userEmail,
      module: module,
    );

    moduleProvider.updateModuleQuizResult(moduleId, score, passed);
  }

  Future<void> savePracticeResult(
    int moduleId,
    double fitScore,
    bool passed, {
    String? imagePath,
  }) async {
    final userId = currentUser?.id ?? 1;
    final userEmail = currentUser?.email;
    final index = modules.indexWhere((m) => m.id == moduleId);
    final module = index != -1 ? modules[index] : null;

    await quizProvider.savePracticeResult(
      moduleId: moduleId,
      fitScore: fitScore,
      passed: passed,
      userId: userId,
      userEmail: userEmail,
      module: module,
      imagePath: imagePath,
    );

    final intScore = (fitScore > 1.0 ? fitScore : fitScore * 100).round().clamp(0, 100);
    moduleProvider.updateModulePracticeResult(moduleId, intScore, passed);
  }

  Future<List<Map<String, dynamic>>> getPracticeAttempts(int moduleId) =>
      quizProvider.getPracticeAttempts(
        moduleId,
        userId: currentUser?.id ?? 1,
        userEmail: currentUser?.email,
      );

  void addUniversalScanResult({required String motifName, required double confidence}) =>
      quizProvider.addUniversalScanResult(motifName: motifName, confidence: confidence);

  // ─────────────────────────────────────────────────────────────────────────
  // DELEGASI OPERASI SINKRONISASI (SYNC)
  // ─────────────────────────────────────────────────────────────────────────

  Future<bool> syncMasterDataFromCloud({bool force = false}) async {
    return await syncProvider.syncMasterDataFromCloud(
      force: force,
      onMasterDataUpdated: (newMotifs, newModules) {
        if (newMotifs.isNotEmpty) moduleProvider.setMotifs(newMotifs);
        if (newModules.isNotEmpty) {
          // Preservasi progres modul yang sedang aktif di memori (nilai tertinggi menang)
          final mergedModules = newModules.map((newMod) {
            final existingIndex = modules.indexWhere((m) => m.id == newMod.id);
            if (existingIndex == -1) return newMod;
            final existing = modules[existingIndex];
            final bestQuizScore =
                (existing.quizScore != null && newMod.quizScore != null)
                    ? max(existing.quizScore!, newMod.quizScore!)
                    : (existing.quizScore ?? newMod.quizScore);
            final bestPracticeScore =
                (existing.practiceScore != null && newMod.practiceScore != null)
                    ? max(existing.practiceScore!, newMod.practiceScore!)
                    : (existing.practiceScore ?? newMod.practiceScore);
            final merged = newMod.copyWith(
              historyDone: existing.historyDone || newMod.historyDone,
              characterDone: existing.characterDone || newMod.characterDone,
              galleryDone: existing.galleryDone || newMod.galleryDone,
              quizDone: existing.quizDone || newMod.quizDone,
              practiceDone: existing.practiceDone || newMod.practiceDone,
              quizScore: bestQuizScore,
              practiceScore: bestPracticeScore,
            );
            return merged.copyWith(
              progressPercent: merged.calculateProgressPercent(),
            );
          }).toList();
          moduleProvider.setModules(mergedModules);
        }
      },
      userId: currentUser?.id,
      userEmail: currentUser?.email,
    );
  }

  Future<bool> syncUserProgressFromServer() async {
    if (currentUser == null) return false;
    return await syncProvider.syncUserProgressFromServer(
      currentUser: currentUser!,
      onReloadProgress: (email) => moduleProvider.loadUserModuleProgress(email, userId: currentUser?.id),
      onHistoriesUpdated: (histories) => quizProvider.setScanHistories(histories),
    );
  }

  Future<int> processOfflineQueue() async {
    if (currentUser == null) return 0;
    return await syncProvider.processOfflineQueue(currentUser: currentUser!);
  }

  /// Menyegarkan data lokal maupun sinkronisasi cloud (saat online) untuk pull-to-refresh.
  Future<({bool isOnline, String message})> refreshAppData() async {
    final isOnline = await syncProvider.checkIsOnlineNow();
    final user = currentUser;

    if (!isOnline) {
      await moduleProvider.loadMasterData(
        userId: user?.id,
        userEmail: user?.email,
      );
      if (user != null) {
        await moduleProvider.loadUserModuleProgress(user.email, userId: user.id);
        await quizProvider.loadScanHistories(user.id, userEmail: user.email);
      }
      notifyListeners();
      return (
        isOnline: false,
        message: 'Mode offline - menampilkan data lokal terbaru',
      );
    }

    if (moduleProvider.modules.isEmpty) {
      await moduleProvider.loadMasterData(
        userId: user?.id,
        userEmail: user?.email,
      );
    }

    await _syncBackground(forceMasterSync: true);
    if (!SupabaseService.instance.isReady && user != null) {
      await moduleProvider.loadUserModuleProgress(user.email, userId: user.id);
      await quizProvider.loadScanHistories(user.id, userEmail: user.email);
    }
    return (
      isOnline: true,
      message: 'Data dan progres berhasil diperbarui',
    );
  }

  Future<void> migrateFreshDatabase() async {
    authProvider.setLoading(true);
    notifyListeners();
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(SyncProvider.masterSyncLastAtKey);
      await prefs.remove(SyncProvider.masterSyncFingerprintKey);
    } catch (_) {}
    SupabaseService.instance.clearUserIdCache();
    moduleProvider.clearLoadedUserTrack();
    await DatabaseHelper.instance.migrateFresh();
    await initApp();
    authProvider.setLoading(false);
    notifyListeners();
  }
}