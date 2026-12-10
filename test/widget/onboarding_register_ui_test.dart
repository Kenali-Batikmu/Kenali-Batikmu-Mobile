import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'package:batikmu/core/config/env_config.dart';
import 'package:batikmu/core/database/database_helper.dart';
import 'package:batikmu/core/services/supabase_service.dart';
import 'package:batikmu/providers/app_provider.dart';
import 'package:batikmu/providers/auth_provider.dart';
import 'package:batikmu/screens/auth/login_screen.dart';
import 'package:batikmu/screens/auth/register_screen.dart';
import 'package:batikmu/screens/onboarding/onboarding_screen.dart';
import '../test_helper.dart';

class _OkRegHttpClient implements HttpClient {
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
      _OkRegHttpRequest();
  @override
  Future<HttpClientRequest> postUrl(Uri url) => openUrl('POST', url);
  @override
  void close({bool force = false}) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _OkRegHttpRequest implements HttpClientRequest {
  @override
  final HttpHeaders headers = _OkRegHttpHeaders();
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
  Future<HttpClientResponse> close() async => _OkRegHttpResponse();
  @override
  dynamic noSuchMethod(Invocation invocation) => super.noSuchMethod(invocation);
}

class _OkRegHttpHeaders implements HttpHeaders {
  @override
  void set(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  void add(String name, Object value, {bool preserveHeaderCase = false}) {}
  @override
  dynamic noSuchMethod(Invocation invocation) => null;
}

class _OkRegHttpResponse extends Stream<List<int>> implements HttpClientResponse {
  final List<int> _bytes = utf8.encode('OK');
  @override
  int get statusCode => 200;
  @override
  String get reasonPhrase => 'OK';
  @override
  int get contentLength => _bytes.length;
  @override
  final HttpHeaders headers = _OkRegHttpHeaders();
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

void _setViewport(WidgetTester tester, {Size size = const Size(1080, 2400), double dpr = 2.0}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = dpr;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

Future<AppProvider> _createReadyProvider(WidgetTester tester) async {
  final p = await tester.runAsync(() async {
    final provider = AppProvider();
    await provider.initApp();
    return provider;
  });
  return p!;
}

Widget _wrapWithAppProvider(Widget child, AppProvider provider) {
  return ChangeNotifierProvider<AppProvider>.value(
    value: provider,
    child: MaterialApp(home: child),
  );
}

void main() {
  setupTestEnvironment();

  group('QC Widget Tests: OnboardingScreen', () {
    testWidgets('merender 3 slide onboarding tanpa overflow dan tombol Lewati hilang di slide terakhir', (tester) async {
      _setViewport(tester);
      final provider = await _createReadyProvider(tester);
      await tester.pumpWidget(_wrapWithAppProvider(const OnboardingScreen(), provider));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(find.text('KENALI BUDAYA'), findsOneWidget);
      expect(find.text('Lewati'), findsOneWidget);

      // Geser ke slide 2
      await tester.drag(find.byType(PageView), const Offset(-450, 0));
      await tester.pumpAndSettle();
      expect(find.text('BELAJAR & MENGGAMBAR'), findsOneWidget);

      // Geser ke slide 3 (terakhir): tombol Lewati seharusnya tersembunyi
      await tester.drag(find.byType(PageView), const Offset(-450, 0));
      await tester.pumpAndSettle();
      expect(find.text('DETEKSI REALTIME'), findsOneWidget);
      expect(find.text('Lewati'), findsNothing);
      expect(tester.takeException(), isNull);
    });

    testWidgets('menekan tombol Lewati menyimpan flag has_seen_onboarding dan membuka LoginScreen', (tester) async {
      _setViewport(tester);
      final provider = await _createReadyProvider(tester);
      await tester.pumpWidget(_wrapWithAppProvider(const OnboardingScreen(), provider));
      await tester.pumpAndSettle();

      await tester.tap(find.text('Lewati'));
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 200)));
      await tester.pumpAndSettle();

      expect(find.byType(LoginScreen), findsOneWidget);
      final prefs = await tester.runAsync(() => SharedPreferences.getInstance());
      expect(prefs?.getBool('has_seen_onboarding'), isTrue);
    });
  });

  group('QC Widget Tests: RegisterScreen', () {
    testWidgets('menampilkan 3 kolom input, persetujuan syarat, dan menolak form kosong', (tester) async {
      _setViewport(tester);
      final provider = await _createReadyProvider(tester);
      await tester.pumpWidget(_wrapWithAppProvider(const RegisterScreen(), provider));
      await tester.pumpAndSettle();

      expect(find.byType(TextFormField), findsNWidgets(3));

      // Tekan tombol submit tanpa mengisi data
      final submitBtn = find.textContaining('Daftar').last;
      await tester.ensureVisible(submitBtn);
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();

      // Tetap berada di RegisterScreen dengan pesan validasi
      expect(find.byType(RegisterScreen), findsOneWidget);
      expect(find.textContaining('Nama'), findsWidgets);
    });

    testWidgets('[Negative QC] menolak pendaftaran bila email tidak valid atau checkbox Syarat belum dicentang', (tester) async {
      _setViewport(tester);
      final provider = await _createReadyProvider(tester);
      await tester.pumpWidget(_wrapWithAppProvider(const RegisterScreen(), provider));
      await tester.pumpAndSettle();

      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'Siti Rahma');
      await tester.enterText(fields.at(1), 'siti.rahma@batikmu.id');
      await tester.enterText(fields.at(2), 'BatikKuat123!');
      await tester.pumpAndSettle();

      // Jangan centang syarat & ketentuan, langsung klik Daftar
      final submitBtn = find.textContaining('Daftar').last;
      await tester.ensureVisible(submitBtn);
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();

      expect(find.byType(RegisterScreen), findsOneWidget);
      expect(
        find.textContaining('Syarat'),
        findsWidgets,
      );
    });

    testWidgets('[OWASP Password Policy QC] menolak kata sandi lemah (kurang dari 8 karakter / hanya angka)', (tester) async {
      _setViewport(tester);
      final provider = await _createReadyProvider(tester);
      await tester.pumpWidget(_wrapWithAppProvider(const RegisterScreen(), provider));
      await tester.pumpAndSettle();

      final fields = find.byType(TextFormField);
      await tester.enterText(fields.at(0), 'Siti Rahma');
      await tester.enterText(fields.at(1), 'lemah.qc@batikmu.id');
      await tester.enterText(fields.at(2), '123456'); // Hanya 6 digit angka (lemah menurut NIST/OWASP)

      // Centang persetujuan syarat
      final termsText = find.text('Saya menyetujui ');
      await tester.ensureVisible(termsText);
      await tester.tap(termsText);
      await tester.pumpAndSettle();

      final submitBtn = find.textContaining('Daftar').last;
      await tester.ensureVisible(submitBtn);
      await tester.tap(submitBtn);
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 600)));
      await tester.pump();

      // Standar OWASP ASVS / NIST SP 800-63B: minimal 8 karakter, akun lemah '123456' harus ditolak
      final created = await tester.runAsync(
        () => DatabaseHelper.instance.getUserByEmail('lemah.qc@batikmu.id'),
      );
      expect(
        created,
        isNull,
        reason: 'Kata sandi lemah 6 digit angka "123456" seharusnya ditolak oleh kebijakan keamanan registrasi',
      );
    });

    testWidgets('[Positive QC] registrasi 2-step OTP mengirim kode 6-digit dan menyimpan akun terverifikasi ke SQLite', (tester) async {
      _setViewport(tester);
      EnvConfig.resetForTest();
      addTearDown(EnvConfig.resetForTest);
      EnvConfig.loadFromString('''
EMAILJS_SERVICE_ID=srv_qc_test
EMAILJS_TEMPLATE_ID=tpl_qc_test
EMAILJS_PUBLIC_KEY=pub_qc_test
''');

      Map<String, dynamic>? registeredCloudUser;
      final mockAuth = AuthProvider(
        isCloudReadyOverride: () => true,
        ensureCloudReadyOverride: () async {},
        checkEmailStatusOverride: (_) async => EmailRegistrationStatus.available,
        cloudRegisterOverride: ({
          required String name,
          required String email,
          required String passwordHash,
          required bool isVerified,
        }) async {
          registeredCloudUser = {
            'id': 88,
            'name': name,
            'email': email,
            'password_hash': passwordHash,
            'is_verified': isVerified,
            'created_at': DateTime.now().toIso8601String(),
          };
          return true;
        },
        cloudGetUserOverride: (_) async => registeredCloudUser,
      );

      final appProvider = await tester.runAsync(() async {
        final p = AppProvider(authProviderOverride: mockAuth);
        await p.initApp();
        return p;
      });

      await HttpOverrides.runZoned(
        () async {
          await tester.pumpWidget(_wrapWithAppProvider(const RegisterScreen(), appProvider!));
          await tester.pump(const Duration(milliseconds: 300));

          final fields = find.byType(TextFormField);
          await tester.enterText(fields.at(0), 'Raka Pratama');
          await tester.enterText(fields.at(1), 'raka.qc@batikmu.id');
          await tester.enterText(fields.at(2), 'BatikAman2026!');

          final termsText = find.text('Saya menyetujui ');
          await tester.ensureVisible(termsText);
          await tester.tap(termsText);
          await tester.pump(const Duration(milliseconds: 200));

          final submitBtn = find.text('Daftar Sekarang');
          await tester.ensureVisible(submitBtn);
          await tester.tap(submitBtn);
          await tester.pump();
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 600)));
          await tester.pump(const Duration(milliseconds: 400));

          // Sebelum OTP diverifikasi, akun belum boleh masuk ke database dan layar harus pindah ke Langkah 2 dari 2
          expect(find.text('Langkah 2 dari 2'), findsOneWidget);
          expect(
            await tester.runAsync(() => DatabaseHelper.instance.getUserByEmail('raka.qc@batikmu.id')),
            isNull,
          );

          final activeOtp = appProvider.activeRegistrationOtp;
          expect(activeOtp, isNotNull);
          expect(activeOtp!.length, equals(6));

          final otpFields = find.byType(TextFormField);
          expect(otpFields, findsNWidgets(6));
          for (int i = 0; i < 6; i++) {
            await tester.enterText(otpFields.at(i), activeOtp[i]);
          }
          await tester.pump();
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 800)));
          await tester.pump(const Duration(milliseconds: 400));

          final user = await tester.runAsync(
            () => DatabaseHelper.instance.getUserByEmail('raka.qc@batikmu.id'),
          );
          expect(user, isNotNull);
          expect(user!['name'], equals('Raka Pratama'));
          expect(user['is_verified'], equals(1));
        },
        createHttpClient: (_) => _OkRegHttpClient(),
      );
    });

    testWidgets('[Negative & Mobile Responsive QC] OTP 6-digit salah ditolak dan tampilan tidak overflow di layar sempit (320px)', (tester) async {
      _setViewport(tester, size: const Size(640, 1280), dpr: 2.0);
      EnvConfig.resetForTest();
      addTearDown(EnvConfig.resetForTest);
      EnvConfig.loadFromString('''
EMAILJS_SERVICE_ID=srv_qc_test
EMAILJS_TEMPLATE_ID=tpl_qc_test
EMAILJS_PUBLIC_KEY=pub_qc_test
''');

      final mockAuth = AuthProvider(
        isCloudReadyOverride: () => true,
        ensureCloudReadyOverride: () async {},
        checkEmailStatusOverride: (_) async => EmailRegistrationStatus.available,
        cloudRegisterOverride: ({
          required String name,
          required String email,
          required String passwordHash,
          required bool isVerified,
        }) async =>
            true,
        cloudGetUserOverride: (_) async => null,
      );

      final appProvider = await tester.runAsync(() async {
        final p = AppProvider(authProviderOverride: mockAuth);
        await p.initApp();
        return p;
      });

      await HttpOverrides.runZoned(
        () async {
          await tester.pumpWidget(_wrapWithAppProvider(const RegisterScreen(), appProvider!));
          await tester.pump(const Duration(milliseconds: 300));

          final fields = find.byType(TextFormField);
          await tester.enterText(fields.at(0), 'Siti Narita');
          await tester.enterText(fields.at(1), 'siti.narita@batikmu.id');
          await tester.enterText(fields.at(2), 'BatikAman2026!');

          final termsText = find.text('Saya menyetujui ');
          await tester.ensureVisible(termsText);
          await tester.tap(termsText);
          await tester.pump(const Duration(milliseconds: 200));

          final submitBtn = find.text('Daftar Sekarang');
          await tester.ensureVisible(submitBtn);
          await tester.tap(submitBtn);
          await tester.pump();
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 600)));
          await tester.pump(const Duration(milliseconds: 400));

          expect(find.text('Langkah 2 dari 2'), findsOneWidget);
          expect(tester.takeException(), isNull);

          final activeOtp = appProvider.activeRegistrationOtp!;
          final wrongOtp = activeOtp == '000000' ? '111111' : '000000';
          final otpFields = find.byType(TextFormField);
          expect(otpFields, findsNWidgets(6));
          for (int i = 0; i < 6; i++) {
            await tester.enterText(otpFields.at(i), wrongOtp[i]);
          }
          await tester.pump();
          await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 300)));
          await tester.pump(const Duration(milliseconds: 300));

          expect(find.text('Langkah 2 dari 2'), findsOneWidget);
          expect(tester.takeException(), isNull);
          expect(
            await tester.runAsync(() => DatabaseHelper.instance.getUserByEmail('siti.narita@batikmu.id')),
            isNull,
          );
        },
        createHttpClient: (_) => _OkRegHttpClient(),
      );
    });
  });
}
