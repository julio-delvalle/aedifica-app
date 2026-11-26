import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:camera_test_app/config/app_config.dart';
import 'package:camera_test_app/config/appearance_controller.dart';
import 'package:camera_test_app/ui/bottom_navbar.dart';
import 'package:camera_test_app/ui/profile/login_page.dart';
import 'package:camera_test_app/ui/profile/registration_page.dart';
import 'package:camera_test_app/ui/theme/graphite_theme.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  AppConfig.assertSupabaseConfigured();

  await Supabase.initialize(
    url: AppConfig.supabaseUrl,
    anonKey: AppConfig.supabasePublishableKey,
  );
  final appearance = AppearanceController();
  await appearance.load();
  runApp(MyApp(appearance: appearance));
}

class MyApp extends StatelessWidget {
  const MyApp({super.key, required this.appearance});

  final AppearanceController appearance;

  @override
  Widget build(BuildContext context) {
    return AppearanceScope(
      controller: appearance,
      child: ValueListenableBuilder<ThemeMode>(
        valueListenable: appearance,
        builder: (context, mode, _) => MaterialApp(
          title: 'Aedifica',
          theme: buildGraphiteTheme(Brightness.light),
          darkTheme: buildGraphiteTheme(Brightness.dark),
          themeMode: mode,
          home: PersistentBottomBarScaffold(),
          routes: {
            '/login': (context) => const LoginPage(),
            '/register': (context) => const RegistrationPage(),
          },
        ),
      ),
    );
  }
}
