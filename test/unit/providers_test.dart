import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:batikmu/core/config/env_config.dart';
import 'package:batikmu/core/services/supabase_service.dart';
import 'package:batikmu/core/utils/password_hasher.dart';
import 'package:batikmu/core/database/database_helper.dart';
import 'package:batikmu/models/app_models.dart';
import 'package:batikmu/providers/auth_provider.dart';
import 'package:batikmu/providers/module_provider.dart';
import 'package:batikmu/providers/quiz_provider.dart';
import 'package:batikmu/providers/theme_provider.dart';
import '../test_helper.dart';

class _TestHttpClient implements HttpClient {
  final int statusCode;
  final String body;
  _TestHttpClient(this.statusCode, this.body);

  @override
  bool autoUncompress = true;
  @override
  Duration? connectionTimeout;
  @override
  Duration idleTimeout = const Duration(seconds: 15);
  @override
  int? maxConnectionsPerHost;
  @override
  String? userAgent;

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) async =>
      _TestHttpRequest(statusCode, body);
  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);
  @override
  void close({bool force = false}) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestHttpRequest implements HttpClientRequest {
  final int statusCode;
  final String body;
  _TestHttpRequest(this.statusCode, this.body);

  @override
  final HttpHeaders headers = _TestHttpHeaders();
  @override
  Encoding encoding = utf8;
  @override
  bool followRedirects = true;
  @override
  int maxRedirects = 5;
  @override
  bool persistentConnection = true;
  @override
  int contentLength = -1;
  @override
  void add(List<int> data) {}
  @override
  Future<void> addStream(Stream<List<int>> stream) async {
    await stream.drain<void>();
  }
  @override
  void write(Object? object) {}
  @override
  Future<HttpClientResponse> close() async =>
      _TestHttpResponse(statusCode, utf8.encode(body));
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _TestHttpHeaders implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _TestHttpResponse extends Stream<List<int>> implements HttpClientResponse {
  @override
  final int statusCode;
  final List<int> _bytes;
  _TestHttpResponse(this.statusCode, this._bytes);

  @override
  String get reasonPhrase => statusCode == 200 ? 'OK' : 'ERROR';
  @override
  int get contentLength => _bytes.length;
  @override
  final HttpHeaders headers = _TestHttpHeaders();
  @override
  bool get isRedirect => false;
  @override
  bool get persistentConnection => false;
  @override
  List<RedirectInfo> get redirects => const [];
  @override
  HttpClientResponseCompressionState get compressionState =>
      HttpClientResponseCompressionState.notCompressed;
  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) =>
      Stream<List<int>>.fromIterable([_bytes]).listen(
        onData,
        onError: onError,
        onDone: onDone,
        cancelOnError: cancelOnError,
      );
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

void main() {
  setupTestEnvironment();

  group('Phase 3 Domain Providers Architecture & Isolation Tests (TC-PROV-01 to TC-PROV-04)', () {
    test('TC-PROV-01: ThemeProvider toggles dark mode and notifies listeners', () async {
      final themeProvider = ThemeProvider(initialDarkMode: false);
      bool notified = false;
      themeProvider.addListener(() => notified = true);

      themeProvider.toggleDarkMode(true);
      expect(themeProvider.isDarkMode, isTrue);
      expect(notified, isTrue);
    });

    test('TC-PROV-02: AuthProvider manages login failure and success cleanly', () async {
      final authProvider = AuthProvider();

      final passHash = PasswordHasher.hashPassword('SekarPass123#');
      await DatabaseHelper.instance.insertUser(
        id: 10,
        name: 'Sekar Test',
        email: 'sekar.test@batikmu.id',
        passwordHash: passHash,
      );

      // Login dengan kredensial salah ditolak
      final fail = await authProvider.login('sekar.test@batikmu.id', 'wrongpass123');
      expect(fail, isFalse);
      expect(authProvider.errorMessage, isNotNull);

      // Login sukses memuat data UserModel asli
      final ok = await authProvider.login('sekar.test@batikmu.id', 'SekarPass123#');
      expect(ok, isTrue);
      expect(authProvider.currentUser, isNotNull);
      expect(authProvider.currentUser!.email, equals('sekar.test@batikmu.id'));
    });

    test('TC-PROV-03: ModuleProvider calculates completion and total metrics dynamically', () async {
      final moduleProvider = ModuleProvider();
      await moduleProvider.loadMasterData(userId: 1, userEmail: 'sekar@batikmu.id');

      expect(moduleProvider.modules.length, equals(20));
      expect(moduleProvider.motifs.length, equals(20));
      expect(moduleProvider.totalModulesCount, equals(20));
      expect(moduleProvider.completedModulesCount, isA<int>());
      expect(moduleProvider.overallProgressPercent, isA<int>());
    });

    test('TC-PROV-04: QuizProvider manages scan histories and practice attempts', () async {
      final quizProvider = QuizProvider();
      await quizProvider.loadScanHistories(1, userEmail: 'sekar@batikmu.id');

      quizProvider.addUniversalScanResult(
        motifName: 'Batik Parang Test',
        confidence: 0.92,
      );

      expect(quizProvider.scanHistories.isNotEmpty, isTrue);
      expect(quizProvider.scanHistories.first.motifName, equals('Batik Parang Test'));
      expect(quizProvider.scannedMotifsCount, equals(quizProvider.scanHistories.length));
    });

    test('TC-PROV-05: Progres modul tetap tersimpan instan via email walau userId cloud berbeda dengan id SQLite lokal', () async {
      final db = await DatabaseHelper.instance.database;
      expect(db, isNotNull);

      final passHash = PasswordHasher.hashPassword('ProgressTest123#');
      final localUserId = await DatabaseHelper.instance.insertUser(
        name: 'Pembelajar FK Test',
        email: 'fk.progress@batikmu.id',
        passwordHash: passHash,
      );
      expect(localUserId, greaterThan(0));

      // Simulasikan ID pengguna dari Supabase berbeda jauh dari ID SQLite lokal (98765 vs localUserId)
      const mismatchedCloudUserId = 98765;
      final moduleProvider = ModuleProvider();
      await moduleProvider.loadMasterData(
        userId: mismatchedCloudUserId,
        userEmail: 'fk.progress@batikmu.id',
      );

      // Saat baru dimuat (belum klik Next), modul tetap 0%
      expect(moduleProvider.modules.firstWhere((m) => m.id == 1).progressPercent, equals(0));

      await moduleProvider.updatePillarProgress(
        1,
        'history',
        userId: mismatchedCloudUserId,
        userEmail: 'fk.progress@batikmu.id',
      );

      // Verifikasi langsung ke SQLite lokal bahwa progres benar-benar tertulis tanpa ditolak FK
      final progressRows = await DatabaseHelper.instance.getUserModuleProgressList(
        mismatchedCloudUserId,
        userEmail: 'fk.progress@batikmu.id',
      );
      final mod1Row = progressRows.firstWhere((r) => r['module_id'] == 1);
      expect(mod1Row['history_done'], equals(1));
      expect(mod1Row['progress_percent'], equals(20));

      // Reload in-memory tetap menjaga progres 20%
      await moduleProvider.loadUserModuleProgress(
        'fk.progress@batikmu.id',
        userId: mismatchedCloudUserId,
      );
      final reloaded = moduleProvider.modules.firstWhere((m) => m.id == 1);
      expect(reloaded.historyDone, isTrue);
      expect(reloaded.progressPercent, equals(20));

      // Uji batas KKM inklusif (>= passingScore 70): tepat nilai 70 harus dihitung lulus (+20%)
      moduleProvider.updateModuleQuizResult(1, 70, true);
      final after70Quiz = moduleProvider.modules.firstWhere((m) => m.id == 1);
      expect(after70Quiz.quizDone, isTrue);
      expect(after70Quiz.quizScore, equals(70));
      expect(after70Quiz.progressPercent, equals(40));
    });

    test('TC-AUTH-VERIFIED-01: Login menolak akun is_verified=false dan meloloskan akun lama is_verified=true', () async {
      final authProvider = AuthProvider();
      final passHash = PasswordHasher.hashPassword('BatikValid123#');

      await DatabaseHelper.instance.insertUser(
        id: 21,
        name: 'Belum Verifikasi',
        email: 'unverified@batikmu.id',
        passwordHash: passHash,
        isVerified: false,
      );
      await DatabaseHelper.instance.insertUser(
        id: 22,
        name: 'Akun Lama',
        email: 'legacy@batikmu.id',
        passwordHash: passHash,
        isVerified: true,
      );

      final failLogin = await authProvider.login('unverified@batikmu.id', 'BatikValid123#');
      expect(failLogin, isFalse);
      expect(authProvider.errorMessage, contains('belum diverifikasi'));
      expect(authProvider.currentUser, isNull);

      final okLogin = await authProvider.login('legacy@batikmu.id', 'BatikValid123#');
      expect(okLogin, isTrue);
      expect(authProvider.currentUser?.isVerified, isTrue);
      expect(authProvider.currentUser?.email, equals('legacy@batikmu.id'));

      expect(UserModel.parseIsVerified(null), isTrue);
      expect(UserModel.parseIsVerified(0), isFalse);
      expect(UserModel.parseIsVerified(false), isFalse);
      expect(UserModel.parseIsVerified(1), isTrue);
    });

    test('TC-AUTH-OTP-02: Registrasi OTP 6-digit gagal saat offline/duplikat/OTP salah dan sukses simpan is_verified=1', () async {
      EnvConfig.resetForTest();
      addTearDown(EnvConfig.resetForTest);
      EnvConfig.loadFromString('''
EMAILJS_SERVICE_ID=srv_test
EMAILJS_TEMPLATE_ID=tpl_test
EMAILJS_PUBLIC_KEY=pub_test
''');

      bool allowRegister = true;
      EmailRegistrationStatus mockStatus = EmailRegistrationStatus.available;
      Map<String, dynamic>? savedCloudUser;

      final auth = AuthProvider(
        isCloudReadyOverride: () => true,
        ensureCloudReadyOverride: () async {},
        checkEmailStatusOverride: (_) async => mockStatus,
        cloudRegisterOverride: ({
          required String name,
          required String email,
          required String passwordHash,
          required bool isVerified,
        }) async {
          if (!allowRegister) return false;
          savedCloudUser = {
            'id': 77,
            'name': name,
            'email': email,
            'password_hash': passwordHash,
            'is_verified': isVerified,
            'created_at': DateTime.now().toIso8601String(),
          };
          return true;
        },
        cloudGetUserOverride: (_) async => savedCloudUser,
      );

      // 1. Tolak email yang sudah terdaftar di Supabase
      mockStatus = EmailRegistrationStatus.alreadyRegistered;
      final dupRes = await auth.requestRegistrationOtp(
        name: 'Pengguna Baru',
        email: 'sudah.ada@batikmu.id',
        password: 'PasswordKuat123!',
      );
      expect(dupRes.isSuccess, isFalse);
      expect(auth.hasPendingRegistration, isFalse);

      // 2. Email tersedia -> kirim OTP 6-digit via EmailJS HTTP 200
      mockStatus = EmailRegistrationStatus.available;
      final reqRes = await HttpOverrides.runZoned(
        () => auth.requestRegistrationOtp(
          name: 'Larasati Batik',
          email: 'larasati@batikmu.id',
          password: 'PasswordKuat123!',
        ),
        createHttpClient: (_) => _TestHttpClient(200, 'OK'),
      );
      expect(reqRes.isSuccess, isTrue);
      expect(auth.hasPendingRegistration, isTrue);
      final otp = auth.activeRegistrationOtp!;
      expect(otp.length, equals(6));

      // 3. Tolak OTP salah hingga batas 5 percobaan
      final wrongOtp = otp == '000000' ? '111111' : '000000';
      for (int attempt = 1; attempt <= 5; attempt++) {
        final okWrong = await auth.verifyRegistrationOtpAndCreateAccount(wrongOtp);
        expect(okWrong, isFalse);
      }
      // Setelah 5x salah, OTP benar pun harus ditolak sebelum kirim ulang OTP baru
      final blockedEvenRight = await auth.verifyRegistrationOtpAndCreateAccount(otp);
      expect(blockedEvenRight, isFalse);
      expect(auth.errorMessage, contains('Terlalu banyak percobaan'));

      // 4. Kirim ulang OTP baru dan verifikasi sukses -> tersimpan di SQLite & cloud dengan is_verified=1
      final resendRes = await HttpOverrides.runZoned(
        () => auth.resendRegistrationOtp(),
        createHttpClient: (_) => _TestHttpClient(200, 'OK'),
      );
      expect(resendRes.isSuccess, isTrue);
      final freshOtp = auth.activeRegistrationOtp!;

      // Simulasi gagal simpan ke server terlebih dahulu
      allowRegister = false;
      final failCloud = await auth.verifyRegistrationOtpAndCreateAccount(freshOtp);
      expect(failCloud, isFalse);
      expect(await DatabaseHelper.instance.getUserByEmail('larasati@batikmu.id'), isNull);

      // Sukses simpan ke server & SQLite
      allowRegister = true;
      final okVerify = await auth.verifyRegistrationOtpAndCreateAccount(freshOtp);
      expect(okVerify, isTrue);
      expect(auth.hasPendingRegistration, isFalse);
      expect(auth.currentUser?.id, equals(77));
      expect(auth.currentUser?.isVerified, isTrue);

      final localUser = await DatabaseHelper.instance.getUserByEmail('larasati@batikmu.id');
      expect(localUser, isNotNull);
      expect(localUser!['id'], equals(77));
      expect(localUser['is_verified'], equals(1));
    });
  });
}
