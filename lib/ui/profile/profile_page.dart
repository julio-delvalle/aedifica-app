import 'package:camera_test_app/ui/bottom_navbar.dart';
import 'package:camera_test_app/ui/inventory/inventory_page.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class ProfilePage extends StatelessWidget {
  const ProfilePage({super.key});

  @override
  Widget build(BuildContext context) {
    final supabase = Supabase.instance.client;
    final user = supabase.auth.currentUser;

    return Scaffold(
      appBar: AppBar(
        title: const Text('Perfil'),
        backgroundColor: Theme.of(context).colorScheme.inversePrimary,
        automaticallyImplyLeading:
            user == null, // Show back button only if user is not logged in
      ),
      body: user == null
          ? _buildLoggedOutView(context)
          : _buildProfileView(context, user),
    );
  }

  Widget _buildLoggedOutView(BuildContext context) {
    return Center(
      child: ElevatedButton(
        onPressed: () {
          // Use the root navigator to ensure the correct Navigator is used
          Navigator.of(context, rootNavigator: true).pushNamed('/login');
        },
        child: const Text('Iniciar sesión'),
      ),
    );
  }

  Widget _buildProfileView(BuildContext context, User user) {
    return Column(
      children: [
        const SizedBox(height: 64),
        Center(
          child: Stack(
            children: [
              const CircleAvatar(
                radius: 50,
                child: Icon(Icons.person, size: 50),
              ),
              Positioned(
                bottom: 0,
                right: 0,
                child: Container(
                  decoration: BoxDecoration(
                    color: Theme.of(context).primaryColor,
                    shape: BoxShape.circle,
                  ),
                  child: const IconButton(
                    icon: Icon(Icons.add, color: Colors.white),
                    onPressed: null, // Add your image picker logic here
                  ),
                ),
              ),
            ],
          ),
        ),
        const SizedBox(height: 16),
        Text(
          user.email ?? 'Usuario',
          style: const TextStyle(
            fontSize: 24,
            fontWeight: FontWeight.bold,
          ),
        ),
        const Text(
          'Toca para editar',
          style: TextStyle(
            color: Colors.grey,
          ),
        ),
        const SizedBox(height: 32),
        Padding(
          padding: const EdgeInsets.symmetric(horizontal: 16.0),
          child: Column(
            children: [
              InkWell(
                onTap: () {
                  // Pushed on this tab's navigator so the bottom bar stays.
                  Navigator.of(context).push(
                    MaterialPageRoute(
                      builder: (context) => const InventoryPage(),
                    ),
                  );
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 16.0),
                  decoration: const BoxDecoration(
                    border: Border(
                      bottom: BorderSide(color: Colors.grey, width: 0.5),
                    ),
                  ),
                  child: const Row(
                    children: [
                      Icon(Icons.inventory_2),
                      SizedBox(width: 16),
                      Text(
                        'Mi inventario',
                        style: TextStyle(fontSize: 16),
                      ),
                      Spacer(),
                      Icon(Icons.chevron_right),
                    ],
                  ),
                ),
              ),
              InkWell(
                onTap: () {
                  // Add your navigation logic here
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 16.0),
                  decoration: const BoxDecoration(
                    border: Border(
                      bottom: BorderSide(color: Colors.grey, width: 0.5),
                    ),
                  ),
                  child: Row(
                    children: const [
                      Icon(Icons.person),
                      SizedBox(width: 16),
                      Text(
                        'Detalles de cuenta',
                        style: TextStyle(fontSize: 16),
                      ),
                      Spacer(),
                      Icon(Icons.chevron_right),
                    ],
                  ),
                ),
              ),
              InkWell(
                onTap: () {
                  // Add your navigation logic here
                },
                child: Container(
                  padding: const EdgeInsets.symmetric(vertical: 16.0),
                  decoration: const BoxDecoration(
                    border: Border(
                      bottom: BorderSide(color: Colors.grey, width: 0.5),
                    ),
                  ),
                  child: Row(
                    children: const [
                      Icon(Icons.help_outline),
                      SizedBox(width: 16),
                      Text(
                        'Ayuda',
                        style: TextStyle(fontSize: 16),
                      ),
                      Spacer(),
                      Icon(Icons.chevron_right),
                    ],
                  ),
                ),
              ),
            ],
          ),
        ),
        const Spacer(),
        Padding(
          padding: const EdgeInsets.all(16.0),
          child: SizedBox(
            width: double.infinity,
            child: ElevatedButton(
              onPressed: () async {
                await Supabase.instance.client.auth.signOut();
                Navigator.of(context, rootNavigator: true).pushAndRemoveUntil(
                  MaterialPageRoute(
                    builder: (context) => PersistentBottomBarScaffold(),
                  ),
                  (route) => false,
                );
              },
              style: ElevatedButton.styleFrom(
                padding: const EdgeInsets.symmetric(vertical: 16),
                shape: RoundedRectangleBorder(
                  borderRadius: BorderRadius.circular(8),
                ),
              ),
              child: const Text(
                'Cerrar sesión',
                style: TextStyle(fontSize: 16),
              ),
            ),
          ),
        ),
      ],
    );
  }
}
