import 'dart:async';

import 'package:camera_test_app/config/appearance_controller.dart';
import 'package:camera_test_app/data/auth_user_source.dart';
import 'package:camera_test_app/ui/bottom_navbar.dart';
import 'package:camera_test_app/ui/theme/graphite_theme.dart';
import 'package:camera_test_app/ui/widgets/graphite_widgets.dart';
import 'package:flutter/material.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// «Perfil»: the account, its session and the app's appearance. The
/// appearance does not depend on the session.
class ProfilePage extends StatefulWidget {
  const ProfilePage({
    super.key,
    this.authUserSource,
    this.emailOf,
    this.signOut,
  });

  /// Injected in tests; default to the Supabase session.
  final AuthUserSource? authUserSource;
  final String? Function()? emailOf;
  final Future<void> Function()? signOut;

  @override
  State<ProfilePage> createState() => _ProfilePageState();
}

class _ProfilePageState extends State<ProfilePage> {
  late final AuthUserSource _auth;
  StreamSubscription<String?>? _subscription;
  bool _signingOut = false;

  @override
  void initState() {
    super.initState();
    _auth = widget.authUserSource ?? AuthUserSource();
    _subscription = _auth.userIdChanges.listen((_) {
      if (mounted) setState(() {});
    });
  }

  @override
  void dispose() {
    _subscription?.cancel();
    super.dispose();
  }

  String? _email() => widget.emailOf != null
      ? widget.emailOf!()
      : Supabase.instance.client.auth.currentUser?.email;

  Future<void> _signOut() async {
    setState(() => _signingOut = true);
    try {
      await (widget.signOut ?? Supabase.instance.client.auth.signOut)();
      if (!mounted) return;
      Navigator.of(context, rootNavigator: true).pushAndRemoveUntil(
        MaterialPageRoute(
          builder: (context) => PersistentBottomBarScaffold(),
        ),
        (route) => false,
      );
    } catch (_) {
      if (!mounted) return;
      setState(() => _signingOut = false);
      ScaffoldMessenger.of(context).showSnackBar(
        const SnackBar(content: Text('No se pudo cerrar la sesión.')),
      );
    }
  }

  @override
  Widget build(BuildContext context) {
    final signedIn = _auth.currentUserId != null;
    final textTheme = Theme.of(context).textTheme;
    final g = GraphiteColors.of(context);
    return Scaffold(
      appBar: const BrandAppBar(),
      body: ListView(
        padding: const EdgeInsets.only(bottom: GraphiteSpacing.xxl),
        children: [
          const PageHeading('Perfil'),
          const SectionTitle('Cuenta'),
          Padding(
            padding: const EdgeInsets.symmetric(
                horizontal: GraphiteSpacing.page, vertical: GraphiteSpacing.s),
            child: Card(
              child: Padding(
                padding: const EdgeInsets.all(GraphiteSpacing.l),
                child: signedIn
                    ? Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Row(
                            children: [
                              CircleAvatar(
                                radius: 24,
                                backgroundColor: g.selection,
                                foregroundColor: g.textPrimary,
                                child: const Icon(Icons.person),
                              ),
                              const SizedBox(width: GraphiteSpacing.m),
                              Expanded(
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.start,
                                  children: [
                                    Text('Sesión iniciada',
                                        style: textTheme.bodySmall),
                                    Text(
                                      _email() ?? 'Usuario',
                                      style: textTheme.titleMedium,
                                    ),
                                  ],
                                ),
                              ),
                            ],
                          ),
                          const SizedBox(height: GraphiteSpacing.l),
                          OutlinedButton.icon(
                            onPressed: _signingOut ? null : _signOut,
                            icon: const Icon(Icons.logout),
                            label: const Text('Cerrar sesión'),
                          ),
                        ],
                      )
                    : Column(
                        crossAxisAlignment: CrossAxisAlignment.stretch,
                        children: [
                          Text('No has iniciado sesión',
                              style: textTheme.titleMedium),
                          const SizedBox(height: GraphiteSpacing.xs),
                          Text(
                            'Inicia sesión para usar tu inventario y tus '
                            'guardados. El catálogo y el escaneo rápido no la '
                            'necesitan.',
                            style: textTheme.bodySmall,
                          ),
                          const SizedBox(height: GraphiteSpacing.l),
                          FilledButton(
                            onPressed: () {
                              // The root navigator, above the tabs.
                              Navigator.of(context, rootNavigator: true)
                                  .pushNamed('/login');
                            },
                            child: const Text('Iniciar sesión'),
                          ),
                        ],
                      ),
              ),
            ),
          ),
          const SectionTitle('Apariencia'),
          const Padding(
            padding: EdgeInsets.symmetric(
                horizontal: GraphiteSpacing.page, vertical: GraphiteSpacing.s),
            child: AppearanceSelector(),
          ),
        ],
      ),
    );
  }
}

/// Sistema / Claro / Oscuro, applied at once and kept between launches.
class AppearanceSelector extends StatelessWidget {
  const AppearanceSelector({super.key});

  @override
  Widget build(BuildContext context) {
    final controller = AppearanceScope.maybeOf(context);
    if (controller == null) return const SizedBox.shrink();
    return SegmentedButton<ThemeMode>(
      showSelectedIcon: false,
      segments: const [
        ButtonSegment(
          value: ThemeMode.system,
          icon: Icon(Icons.brightness_auto_outlined),
          label: Text('Sistema'),
        ),
        ButtonSegment(
          value: ThemeMode.light,
          icon: Icon(Icons.light_mode_outlined),
          label: Text('Claro'),
        ),
        ButtonSegment(
          value: ThemeMode.dark,
          icon: Icon(Icons.dark_mode_outlined),
          label: Text('Oscuro'),
        ),
      ],
      selected: {controller.value},
      onSelectionChanged: (selection) => controller.select(selection.first),
    );
  }
}
