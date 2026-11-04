import 'package:camera_test_app/data/auth_user_source.dart';
import 'package:camera_test_app/data/saved_models_repository.dart';
import 'package:camera_test_app/ui/build/build_page.dart';
import 'package:camera_test_app/ui/home/home_page.dart';
import 'package:camera_test_app/ui/inventory/inventory_page.dart';
import 'package:camera_test_app/ui/pop_to_root.dart';
import 'package:camera_test_app/ui/profile/profile_page.dart';
import 'package:camera_test_app/ui/saved/saved_models_controller.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';

/// The bottom bar's tabs, in display order.
enum AppTab { home, build, inventory, profile }

/// The three views of «Construir».
enum BuildSection { explore, withMyPieces, saved }

/// Lets any page switch tab (e.g. Inicio's «Ver más» opens Construir → Con
/// mis piezas) and know which tab is showing.
class AppShellScope extends InheritedWidget {
  const AppShellScope({
    super.key,
    required this.selectedTab,
    required this.buildSection,
    required this.goTo,
    required super.child,
  });

  final ValueListenable<AppTab> selectedTab;
  final ValueNotifier<BuildSection> buildSection;
  final void Function(AppTab tab, {BuildSection? section}) goTo;

  static AppShellScope? maybeOf(BuildContext context) =>
      context.getInheritedWidgetOfExactType<AppShellScope>();

  @override
  bool updateShouldNotify(AppShellScope oldWidget) => false;
}

class PersistentBottomBarScaffold extends StatefulWidget {
  /// The tabs, in the order of the bottom bar.
  final List<PersistentTabItem> items = [
    PersistentTabItem(
      tab: const HomePage(),
      navigatorkey: GlobalKey<NavigatorState>(),
      title: 'Inicio',
      icon: Icons.home_outlined,
      selectedIcon: Icons.home,
    ),
    PersistentTabItem(
      tab: const BuildPage(),
      navigatorkey: GlobalKey<NavigatorState>(),
      title: 'Construir',
      icon: Icons.view_in_ar_outlined,
      selectedIcon: Icons.view_in_ar,
    ),
    PersistentTabItem(
      tab: const InventoryPage(),
      navigatorkey: GlobalKey<NavigatorState>(),
      title: 'Inventario',
      icon: Icons.inventory_2_outlined,
      selectedIcon: Icons.inventory_2,
    ),
    PersistentTabItem(
      tab: const ProfilePage(),
      navigatorkey: GlobalKey<NavigatorState>(),
      title: 'Perfil',
      icon: Icons.person_outline,
      selectedIcon: Icons.person,
    ),
  ];

  PersistentBottomBarScaffold({
    super.key,
    this.authUserSource,
    this.savedModelsRepository,
  });

  /// Injected in tests; default to the Supabase session and the repository
  /// chosen by SavedModelsRepository.fromEnvironment.
  final AuthUserSource? authUserSource;
  final SavedModelsRepository? savedModelsRepository;

  @override
  State<PersistentBottomBarScaffold> createState() =>
      _PersistentBottomBarScaffoldState();
}

class _PersistentBottomBarScaffoldState
    extends State<PersistentBottomBarScaffold> {
  final _selectedTab = ValueNotifier<AppTab>(AppTab.home);
  final _buildSection = ValueNotifier<BuildSection>(BuildSection.explore);
  late final SavedModelsController _savedModels;

  @override
  void initState() {
    super.initState();
    _savedModels = SavedModelsController(
      repository: widget.savedModelsRepository ??
          SavedModelsRepository.fromEnvironment(),
      authUserSource: widget.authUserSource ?? AuthUserSource(),
    )..start();
  }

  @override
  void dispose() {
    _savedModels.dispose();
    _selectedTab.dispose();
    _buildSection.dispose();
    super.dispose();
  }

  void _goTo(AppTab tab, {BuildSection? section}) {
    if (section != null) _buildSection.value = section;
    if (_selectedTab.value != tab) {
      setState(() => _selectedTab.value = tab);
    }
  }

  void _onDestinationSelected(int index) {
    final tab = AppTab.values[index];
    if (tab == _selectedTab.value) {
      // Pop the current tab to its root, stopping at any route whose
      // PopScope refuses to leave (e.g. a pending adjustment).
      final navigator = widget.items[index].navigatorkey?.currentState;
      if (navigator != null) popToRootRespectingPopScopes(navigator);
    } else {
      _goTo(tab);
    }
  }

  @override
  Widget build(BuildContext context) {
    final selected = _selectedTab.value.index;
    return AppShellScope(
      selectedTab: _selectedTab,
      buildSection: _buildSection,
      goTo: _goTo,
      child: SavedModelsScope(
        controller: _savedModels,
        child: WillPopScope(
          onWillPop: () async {
            /// Check if the current tab can be popped
            final navigator = widget.items[selected].navigatorkey?.currentState;
            if (navigator?.canPop() ?? false) {
              // maybePop (not pop) so a route's PopScope can veto system back.
              navigator!.maybePop();
              return false;
            }
            // if current tab can't be popped then use the root navigator
            return true;
          },
          child: Scaffold(
            /// IndexedStack keeps every tab's state and its own navigator.
            body: IndexedStack(
              index: selected,
              children: widget.items
                  .map((page) => Navigator(
                        key: page.navigatorkey,
                        onGenerateInitialRoutes: (navigator, initialRoute) {
                          return [
                            MaterialPageRoute(builder: (context) => page.tab)
                          ];
                        },
                      ))
                  .toList(),
            ),
            bottomNavigationBar: NavigationBar(
              selectedIndex: selected,
              onDestinationSelected: _onDestinationSelected,
              destinations: [
                for (final item in widget.items)
                  NavigationDestination(
                    icon: Icon(item.icon),
                    selectedIcon: Icon(item.selectedIcon ?? item.icon),
                    label: item.title,
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}

/// Model class that holds the tab info for the [PersistentBottomBarScaffold]
class PersistentTabItem {
  final Widget tab;
  final GlobalKey<NavigatorState>? navigatorkey;
  final String title;
  final IconData icon;
  final IconData? selectedIcon;

  PersistentTabItem({
    required this.tab,
    this.navigatorkey,
    required this.title,
    required this.icon,
    this.selectedIcon,
  });
}
