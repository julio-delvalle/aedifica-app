import 'package:flutter/material.dart';
import 'package:shared_preferences/shared_preferences.dart';

/// Where the appearance choice is kept between launches. A seam so tests
/// never touch the platform's preferences.
abstract class AppearanceStore {
  Future<ThemeMode?> load();
  Future<void> save(ThemeMode mode);
}

/// Stored in shared_preferences under its own key: SessionManager only
/// clears its user keys, so signing out never resets the appearance.
class SharedPreferencesAppearanceStore implements AppearanceStore {
  static const String _key = 'appearance';

  @override
  Future<ThemeMode?> load() async {
    final prefs = await SharedPreferences.getInstance();
    return switch (prefs.getString(_key)) {
      'light' => ThemeMode.light,
      'dark' => ThemeMode.dark,
      'system' => ThemeMode.system,
      _ => null,
    };
  }

  @override
  Future<void> save(ThemeMode mode) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(_key, mode.name);
  }
}

/// Sistema / Claro / Oscuro, chosen in Perfil.
class AppearanceController extends ValueNotifier<ThemeMode> {
  AppearanceController({AppearanceStore? store})
      : _store = store ?? SharedPreferencesAppearanceStore(),
        super(ThemeMode.system);

  final AppearanceStore _store;

  /// Applies the stored choice, if any; failures keep the system default.
  Future<void> load() async {
    try {
      final stored = await _store.load();
      if (stored != null) value = stored;
    } catch (_) {}
  }

  /// Applies [mode] at once; the stored copy is best effort.
  Future<void> select(ThemeMode mode) async {
    value = mode;
    try {
      await _store.save(mode);
    } catch (_) {}
  }
}

/// Gives the widget tree access to the app's [AppearanceController].
class AppearanceScope extends InheritedNotifier<AppearanceController> {
  const AppearanceScope({
    super.key,
    required AppearanceController controller,
    required super.child,
  }) : super(notifier: controller);

  static AppearanceController? maybeOf(BuildContext context) =>
      context.dependOnInheritedWidgetOfExactType<AppearanceScope>()?.notifier;
}
