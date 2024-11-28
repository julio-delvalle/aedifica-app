import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:camera_test_app/ui/bottom_navbar.dart';
import 'package:camera_test_app/ui/profile/login_page.dart'; // Import your login page
import 'package:camera_test_app/ui/profile/registration_page.dart'; // Import your registration page
import 'package:camera_test_app/ui/profile/profile_page.dart'; // Import your profile page

Future<void> main() async {
WidgetsFlutterBinding.ensureInitialized();

await Supabase.initialize(
  url: 'https://bindieohyrpveakszzkn.supabase.co',
  anonKey: 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImJpbmRpZW9oeXJwdmVha3N6emtuIiwicm9sZSI6ImFub24iLCJpYXQiOjE3MjkxODY0NDcsImV4cCI6MjA0NDc2MjQ0N30.J6UZnRBQDqiaQ3ZLCThYaFlF6rELZjEZa4aBYK3g_-s',
);
runApp(const MyApp());
}

class MyApp extends StatelessWidget {
const MyApp({super.key});

@override
Widget build(BuildContext context) {
  return MaterialApp(
    title: 'Test de cámara',
    theme: ThemeData(
      colorScheme: ColorScheme.fromSeed(seedColor: Colors.orangeAccent),
      useMaterial3: true,
    ),
    home: PersistentBottomBarScaffold(),
    routes: {
      '/login': (context) => const LoginPage(),
      '/register': (context) => const RegistrationPage(),
      '/profile': (context) => const ProfilePage(),
      // Add other routes if needed
    },
  );
}
}