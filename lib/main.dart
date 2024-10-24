import 'package:camera_test_app/ui/bottom_navbar.dart';
import 'package:flutter/material.dart';

import 'package:supabase_flutter/supabase_flutter.dart';

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();

  await Supabase.initialize(
    url: 'https://bindieohyrpveakszzkn.supabase.co',
    anonKey: 'eyJhbGciOiJIUzI1NiIsInR5cCI6IkpXVCJ9.eyJpc3MiOiJzdXBhYmFzZSIsInJlZiI6ImJpbmRpZW9oeXJwdmVha3N6emtuIiwicm9sZSI6ImFub24iLCJpYXQiOjE3MjkxODY0NDcsImV4cCI6MjA0NDc2MjQ0N30.J6UZnRBQDqiaQ3ZLCThYaFlF6rELZjEZa4aBYK3g_-s',
  );
  runApp(MyApp());
}

class MyApp extends StatelessWidget {
  const MyApp({super.key});

  // This widget is the root of your application.
  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Test de cámara',
      theme: ThemeData(
        colorScheme: ColorScheme.fromSeed(seedColor: Colors.orangeAccent),
        useMaterial3: true,
      ),
      home: PersistentBottomBarScaffold(),
    );
  }
}


