import 'package:camera_test_app/ui/home/camera_screen.dart';
import 'package:camera_test_app/ui/pop_to_root.dart';
import 'package:camera_test_app/ui/profile/profile_page.dart';
import 'package:camera_test_app/ui/search/search_main_page.dart';
import 'package:camera_test_app/ui/savedModels/saved_models_page.dart';
import 'package:flutter/material.dart';


class PersistentBottomBarScaffold extends StatefulWidget {
  /// pass the required items for the tabs and BottomNavigationBar
  final List<PersistentTabItem> items = [
          PersistentTabItem(
            tab: CameraScreen(),
            navigatorkey: GlobalKey<NavigatorState>(), title: 'Inicio', icon: Icons.home,
          ),
          PersistentTabItem(
            tab: SavedModelsPage(),
            navigatorkey: GlobalKey<NavigatorState>(), title: 'Mis modelos', icon: Icons.bookmark,
          ),
          PersistentTabItem(
            tab: SearchMainPage(),
            navigatorkey: GlobalKey<NavigatorState>(), title: 'Descubrir', icon: Icons.search,
          ),
          PersistentTabItem(
            tab: ProfilePage(),
            navigatorkey: GlobalKey<NavigatorState>(), title: 'Perfil', icon: Icons.person,
          ),
        ];

  

  PersistentBottomBarScaffold({Key? key}) : super(key: key);

  @override
  _PersistentBottomBarScaffoldState createState() =>
      _PersistentBottomBarScaffoldState();
}

class _PersistentBottomBarScaffoldState
    extends State<PersistentBottomBarScaffold> {
  int _selectedTab = 0;

  @override
  Widget build(BuildContext context) {
    return WillPopScope(
      onWillPop: () async {
        /// Check if curent tab can be popped
        if (widget.items[_selectedTab].navigatorkey?.currentState?.canPop() ??
            false) {
          // maybePop (not pop) so a route's PopScope can veto system back.
          widget.items[_selectedTab].navigatorkey?.currentState?.maybePop();
          return false;
        } else {
          // if current tab can't be popped then use the root navigator
          return true;
        }
      },
      child: Scaffold(
        /// Using indexedStack to maintain the order of the tabs and the state of the
        /// previously opened tab
        body: IndexedStack(
          index: _selectedTab,
          children: widget.items
              .map((page) => Navigator(
                    /// Each tab is wrapped in a Navigator so that naigation in
                    /// one tab can be independent of the other tabs
                    key: page.navigatorkey,
                    onGenerateInitialRoutes: (navigator, initialRoute) {
                      return [
                        MaterialPageRoute(builder: (context) => page.tab)
                      ];
                    },
                  ))
              .toList(),
        ),

        /// Define the persistent bottom bar
        bottomNavigationBar: BottomNavigationBar(
          type: BottomNavigationBarType.fixed,
          currentIndex: _selectedTab,
          onTap: (index) {
            /// Check if the tab that the user is pressing is currently selected
            if (index == _selectedTab) {
              /// Pop the current tab to its root, stopping at any route
              /// whose PopScope refuses to leave (e.g. a pending adjustment).
              final navigator = widget.items[index].navigatorkey?.currentState;
              if (navigator != null) popToRootRespectingPopScopes(navigator);

              /// if you want to pop the current tab to its last page
              /// then use
              // widget.items[index].navigatorkey?.currentState?.pop();
            } else {
              setState(() {
                _selectedTab = index;
              });
            }
          },
          items: widget.items
              .map((item) => BottomNavigationBarItem(
                  icon: Icon(item.icon), label: item.title))
              .toList(),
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

  PersistentTabItem(
      {required this.tab,
      this.navigatorkey,
      required this.title,
      required this.icon});
}
