import 'package:camera_test_app/ui/bottom_navbar.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class LoginPage extends StatefulWidget {
const LoginPage({super.key});

@override
_LoginPageState createState() => _LoginPageState();
}

class _LoginPageState extends State<LoginPage> {
final _emailController = TextEditingController();
final _passwordController = TextEditingController();
final _supabase = Supabase.instance.client;

Future<void> _login() async {
  final email = _emailController.text;
  final password = _passwordController.text;

  try {
    final response = await _supabase.auth.signInWithPassword(email: email, password: password);
    if (response.user != null) {
      // Navigate to the profile page or home page
      Navigator.of(context, rootNavigator: true).pushAndRemoveUntil(
        MaterialPageRoute(
          builder: (context) => PersistentBottomBarScaffold(),
        ),
        (route) => false,
      );
    } else {
      // Handle login error
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('Login failed')),
      );
    }
  } catch (error) {
    // Handle error
    String errorMessage = 'An error occurred';
    if (error is AuthException) {
      switch (error.message) {
        case 'Invalid login credentials':
          errorMessage = 'Correo o contraseña inválidos';
          break;
        case 'Email not confirmed':
          errorMessage = 'Por favor verifica tu correo antes de iniciar sesión';
          break;
        case 'Invalid email':
          errorMessage = 'Por favor ingresa un correo válido';
          break;
        case 'Password should be at least 6 characters':
          errorMessage = 'La contraseña debe tener al menos 6 caracteres';
          break;
      }
    }
    ScaffoldMessenger.of(context).showSnackBar(
      SnackBar(content: Text(errorMessage)),
    );
  }
}

@override
Widget build(BuildContext context) {
  return Scaffold(
    appBar: AppBar(title: const Text('Iniciar sesión')),
    body: Padding(
      padding: const EdgeInsets.all(16.0),
      child: Column(
        mainAxisAlignment: MainAxisAlignment.center,
        children: [
          TextField(
            controller: _emailController,
            decoration: const InputDecoration(labelText: 'Correo'),
          ),
          TextField(
            controller: _passwordController,
            decoration: const InputDecoration(labelText: 'Contraseña'),
            obscureText: true,
          ),
          const SizedBox(height: 20),
          ElevatedButton(
            onPressed: _login,
            child: const Text('Iniciar sesión'),
          ),
          const SizedBox(height: 20),
          TextButton(
            onPressed: () {
              Navigator.pushNamed(context, '/register');
            },
            child: const Text('¿No tienes una cuenta? Regístrate aquí'),
          ),
        ],
      ),
    ),
  );
}
}