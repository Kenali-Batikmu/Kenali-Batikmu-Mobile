import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:provider/provider.dart';
import 'package:batikmu/models/app_models.dart';
import 'package:batikmu/providers/app_provider.dart';
import 'package:batikmu/providers/sync_provider.dart';
import 'package:batikmu/screens/modules/quiz_result_screen.dart';
import 'package:batikmu/screens/modules/theory_quiz_screen.dart';
import 'package:batikmu/screens/modules/widgets/pillar_quiz_preview.dart';
import 'package:batikmu/widgets/kb_connectivity_banner.dart';
import 'package:batikmu/widgets/kb_elastic_refresh.dart';
import '../test_helper.dart';

void _setPhoneViewport(WidgetTester tester) {
  tester.view.physicalSize = const Size(1280, 2400);
  tester.view.devicePixelRatio = 2.0;
  addTearDown(() {
    tester.view.resetPhysicalSize();
    tester.view.resetDevicePixelRatio();
  });
}

void main() {
  setupTestEnvironment();

  group('New Features Widget Tests', () {
    testWidgets('QuizResultScreen displays pass and retry variants and triggers callbacks', (tester) async {
      _setPhoneViewport(tester);
      final module = ModuleModel(
        id: 1,
        motifId: 1,
        title: 'Batik Parang',
        description: 'Uji modul',
        orderNo: 1,
        passingScore: 70,
        progressPercent: 80,
      );

      bool reviewed = false;
      bool retried = false;
      bool wentMenu = false;

      // 1. State Lulus
      await tester.pumpWidget(
        MaterialApp(
          home: QuizResultScreen(
            module: module,
            score: 85,
            correctCount: 8,
            totalQuestions: 10,
            elapsed: const Duration(minutes: 1, seconds: 42),
            passed: true,
            moduleProgressPercent: 80,
            onReviewAnswers: () => reviewed = true,
            onRetryQuiz: () => retried = true,
            onBackToMenu: () => wentMenu = true,
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 900));

      expect(find.text('Selamat! Kamu Lulus'), findsOneWidget);
      expect(find.text('85'), findsOneWidget);
      expect(find.text('8 Soal'), findsOneWidget);
      expect(find.text('2 Soal'), findsOneWidget);
      expect(find.text('01:42 menit'), findsOneWidget);
      expect(find.text('85%'), findsOneWidget);

      await tester.tap(find.text('Lihat Pembahasan'));
      await tester.pump();
      expect(reviewed, isTrue);

      await tester.tap(find.text('Ulangi Kuis'));
      await tester.pump();
      expect(retried, isTrue);

      await tester.tap(find.text('Ke Menu Modul'));
      await tester.pump();
      expect(wentMenu, isTrue);

      // 2. State Belum Lulus (Belajar Lagi)
      await tester.pumpWidget(
        MaterialApp(
          home: QuizResultScreen(
            module: module,
            score: 50,
            correctCount: 5,
            totalQuestions: 10,
            elapsed: const Duration(seconds: 45),
            passed: false,
            moduleProgressPercent: 60,
            onReviewAnswers: () {},
            onRetryQuiz: () {},
            onBackToMenu: () {},
          ),
        ),
      );
      await tester.pump(const Duration(milliseconds: 900));

      expect(find.text('Tetap Semangat! Belajar Lagi'), findsOneWidget);
      expect(find.text('50'), findsOneWidget);
    });

    testWidgets('TheoryQuizScreen navigates to QuizResultScreen on submit then reveals discussion on Lihat Pembahasan', (tester) async {
      _setPhoneViewport(tester);
      final provider = await tester.runAsync(() async {
        final p = AppProvider();
        await p.initApp();
        return p;
      });

      final mod1 = provider!.modules.first;
      await tester.pumpWidget(
        ChangeNotifierProvider<AppProvider>.value(
          value: provider,
          child: MaterialApp(home: TheoryQuizScreen(module: mod1)),
        ),
      );
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 500)));
      await tester.pump();

      final allOptA = find.textContaining('A. ');
      expect(allOptA, findsNWidgets(10));
      for (int i = 0; i < 10; i++) {
        await tester.ensureVisible(allOptA.at(i));
        await tester.tap(allOptA.at(i));
        await tester.pump();
      }

      final submitBtn = find.textContaining('Kumpulkan');
      await tester.ensureVisible(submitBtn);
      await tester.tap(submitBtn);
      await tester.pumpAndSettle();

      // Halaman QuizResultScreen tampil terlebih dahulu sebelum pembahasan
      expect(find.byType(QuizResultScreen), findsOneWidget);
      expect(find.text('Lihat Pembahasan'), findsOneWidget);

      await tester.tap(find.text('Lihat Pembahasan'));
      await tester.pumpAndSettle();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 400)));
      await tester.pump();

      expect(find.byType(QuizResultScreen), findsNothing);
      expect(find.textContaining('Skor Akhir:'), findsOneWidget);
    });

    testWidgets('KbConnectivityOverlay shows offline indicator initially when offline and online toast on reconnect', (tester) async {
      _setPhoneViewport(tester);
      const connectivityEventChannelName =
          'dev.fluttercommunity.plus/connectivity_status';
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(
        const MethodChannel(connectivityEventChannelName),
        (_) async => null,
      );

      final syncProvider = SyncProvider();
      addTearDown(syncProvider.disposeListener);

      syncProvider.setupConnectivityListener(() async {});
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 50)));

      await tester.pumpWidget(
        ChangeNotifierProvider<SyncProvider>.value(
          value: syncProvider,
          child: const MaterialApp(
            builder: _buildWithOverlay,
            home: Scaffold(body: Center(child: Text('Konten'))),
          ),
        ),
      );
      await tester.pump();

      expect(find.textContaining('Mode Offline'), findsOneWidget);

      // Pastikan banner Mode Offline hilang otomatis setelah 3 detik + animasi fade out
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.textContaining('Mode Offline'), findsNothing);

      // Simulasikan pulih ke WiFi
      final encoded = const StandardMethodCodec().encodeSuccessEnvelope(['wifi']);
      await tester.runAsync(() async {
        await messenger.handlePlatformMessage(
          connectivityEventChannelName,
          encoded,
          (_) {},
        );
        await Future<void>.delayed(const Duration(milliseconds: 50));
      });
      await tester.pump();

      expect(find.textContaining('Kembali online'), findsOneWidget);
      // Habiskan timer toast 3 detik dan pastikan hilang otomatis
      await tester.pump(const Duration(seconds: 3));
      await tester.pumpAndSettle();
      expect(find.textContaining('Kembali online'), findsNothing);
    });

    testWidgets('KbElasticRefresh triggers onRefresh callback on pull down', (tester) async {
      _setPhoneViewport(tester);
      bool refreshed = false;

      await tester.pumpWidget(
        MaterialApp(
          home: Scaffold(
            body: KbElasticRefresh(
              onRefresh: () async {
                refreshed = true;
              },
              child: SingleChildScrollView(
                physics: const BouncingScrollPhysics(
                  parent: AlwaysScrollableScrollPhysics(),
                ),
                child: SizedBox(
                  height: 900,
                  child: const Align(
                    alignment: Alignment.topCenter,
                    child: Padding(
                      padding: EdgeInsets.all(24),
                      child: Text('Konten Segarkan'),
                    ),
                  ),
                ),
              ),
            ),
          ),
        ),
      );

      await tester.drag(find.text('Konten Segarkan'), const Offset(0, 180));
      await tester.pump();
      await tester.runAsync(() => Future<void>.delayed(const Duration(milliseconds: 600)));
      await tester.pumpAndSettle();

      expect(refreshed, isTrue);
    });

    testWidgets('ModuleModel.headerTitle and PillarQuizPreview keep Kuis Teori visible when score badge is shown', (tester) async {
      _setPhoneViewport(tester);
      final provider = await tester.runAsync(() async {
        final p = AppProvider();
        await p.initApp();
        return p;
      });
      final betawi = ModuleModel(
        id: 1,
        motifId: 1,
        title: 'Batik Betawi',
        description: 'Deskripsi modul',
        orderNo: 1,
        passingScore: 70,
        quizDone: true,
        quizScore: 60,
      );
      expect(betawi.headerTitle, equals('Modul Betawi'));

      await tester.pumpWidget(
        ChangeNotifierProvider<AppProvider>.value(
          value: provider!,
          child: MaterialApp(
            home: Scaffold(
              body: SingleChildScrollView(
                child: PillarQuizPreview(module: betawi, isDark: false),
              ),
            ),
          ),
        ),
      );
      await tester.pump();

      expect(find.text('Kuis Teori'), findsOneWidget);
      expect(find.text('Nilai: 60% (Belum Lulus)'), findsOneWidget);
      final titleSize = tester.getSize(find.text('Kuis Teori'));
      expect(titleSize.width, greaterThan(60));
    });
  });
}

Widget _buildWithOverlay(BuildContext context, Widget? child) {
  return KbConnectivityOverlay(child: child ?? const SizedBox.shrink());
}
