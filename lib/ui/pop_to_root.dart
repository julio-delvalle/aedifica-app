import 'package:flutter/widgets.dart';

/// Pops [navigator] back to its first route one route at a time, asking each
/// route first (like the system back button does), and stops at the first
/// route that refuses to leave, e.g. a PopScope with canPop: false.
///
/// Unlike popUntil((route) => route.isFirst), this never force-closes a
/// route that vetoed its pop. maybePop() returns true for a vetoed pop too,
/// so progress is judged by whether the top route is still active, which
/// also guarantees the loop ends.
Future<void> popToRootRespectingPopScopes(NavigatorState navigator) async {
  while (navigator.mounted && navigator.canPop()) {
    final top = _topRoute(navigator);
    await navigator.maybePop();
    if (!navigator.mounted || top == null || top.isActive) return;
  }
}

Route<dynamic>? _topRoute(NavigatorState navigator) {
  Route<dynamic>? top;
  // The predicate is checked on the top route first; returning true stops
  // popUntil there, so this only reads the route and pops nothing.
  navigator.popUntil((route) {
    top = route;
    return true;
  });
  return top;
}
