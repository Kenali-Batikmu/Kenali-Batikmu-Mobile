import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter_native_splash/flutter_native_splash.dart';
import 'package:provider/provider.dart';
import 'package:shared_preferences/shared_preferences.dart';
import 'core/config/env_config.dart';
import 'core/services/supabase_service.dart';
import 'core/theme/app_theme.dart';
import 'providers/app_provider.dart';
import 'providers/auth_provider.dart';
import 'providers/module_provider.dart';
import 'providers/quiz_provider.dart';
import 'providers/sync_provider.dart';
import 'providers/theme_provider.dart';
import 'screens/auth/login_screen.dart';
import 'screens/dashboard/main_navigation_screen.dart';
import 'screens/onboarding/onboarding_screen.dart';
import 'widgets/kb_connectivity_banner.dart';

void main() async {
  final widgetsBinding = WidgetsFlutterBinding.ensureInitialized();
  FlutterNativeSplash.preserve(widgetsBinding: widgetsBinding);

  // Muat konfigurasi .env dan SharedPreferences secara paralel agar splash tidak tertahan
  final prefsFuture = SharedPreferences.getInstance();
  await EnvConfig.load();
  final prefs = await prefsFuture;

  // Inisialisasi Cloud Supabase berjalan di latar belakang (non-blocking)
  unawaited(SupabaseService.instance.initialize());

  // Baca status sesi dan preferensi perangkat
  final isLoggedIn = prefs.getBool('is_logged_in') ?? false;
  final hasSeenOnboarding = prefs.getBool('has_seen_onboarding') ?? false;
  final savedEmail = prefs.getString('logged_user_email');

  // Logika Navigasi Awal:
  // 1. Jika sesi tersimpan aktif (ingat saya) -> Beranda
  // 2. Jika sudah pernah onboarding namun sesi tidak tersimpan / logout -> Login
  // 3. Jika pengguna baru pertama kali buka aplikasi -> Onboarding
  final Widget initialScreen;
  if (isLoggedIn) {
    initialScreen = const MainNavigationScreen();
  } else if (hasSeenOnboarding) {
    initialScreen = const LoginScreen();
  } else {
    initialScreen = const OnboardingScreen();
  }

  final appProvider = AppProvider(
    initialIsLoggedIn: isLoggedIn,
    initialEmail: savedEmail,
  );

  // Hilangkan splash screen setelah inisialisasi awal selesai
  FlutterNativeSplash.remove();

  runApp(
    MultiProvider(
      providers: [
        ChangeNotifierProvider<AppProvider>.value(value: appProvider),
        ChangeNotifierProvider<AuthProvider>.value(value: appProvider.authProvider),
        ChangeNotifierProvider<ModuleProvider>.value(value: appProvider.moduleProvider),
        ChangeNotifierProvider<QuizProvider>.value(value: appProvider.quizProvider),
        ChangeNotifierProvider<SyncProvider>.value(value: appProvider.syncProvider),
        ChangeNotifierProvider<ThemeProvider>.value(value: appProvider.themeProvider),
      ],
      child: KenaliBatikmuApp(initialScreen: initialScreen),
    ),
  );
}

class KenaliBatikmuApp extends StatelessWidget {
  final Widget initialScreen;
  const KenaliBatikmuApp({super.key, required this.initialScreen});

  @override
  Widget build(BuildContext context) {
    final provider = context.watch<AppProvider>();

    return MaterialApp(
      title: 'Kenali Batikmu',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.lightTheme,
      darkTheme: AppTheme.darkTheme,
      themeMode: provider.isDarkMode ? ThemeMode.dark : ThemeMode.light,
      builder: (context, child) {
        if (child == null) return const SizedBox.shrink();
        return KbConnectivityOverlay(child: child);
      },
      home: initialScreen,
    );
  }
}
