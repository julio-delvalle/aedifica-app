// Tests for popToRootRespectingPopScopes, the helper the bottom bar uses when
// the already-selected tab is tapped. Plain test routes only: no app screens
// and no Supabase.

import 'package:camera_test_app/ui/pop_to_root.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

/// A route that can refuse to be popped, counting every refusal.
class GuardPage extends StatelessWidget {
  const GuardPage({super.key, required this.canPop, required this.onVetoed});

  final ValueNotifier<bool> canPop;
  final VoidCallback onVetoed;

  @override
  Widget build(BuildContext context) {
    return ValueListenableBuilder<bool>(
      valueListenable: canPop,
      builder: (context, value, _) => PopScope(
        canPop: value,
        onPopInvokedWithResult: (didPop, result) {
          if (!didPop) onVetoed();
        },
        child: const Scaffold(body: Text('guard')),
      ),
    );
  }
}

Route<void> page(String label) =>
    MaterialPageRoute(builder: (context) => Scaffold(body: Text(label)));

void main() {
  late GlobalKey<NavigatorState> navigatorKey;

  Future<NavigatorState> pumpRoot(WidgetTester tester) async {
    navigatorKey = GlobalKey<NavigatorState>();
    await tester.pumpWidget(MaterialApp(
      navigatorKey: navigatorKey,
      home: const Scaffold(body: Text('root')),
    ));
    return navigatorKey.currentState!;
  }

  Future<void> push(WidgetTester tester, Route<void> route) async {
    navigatorKey.currentState!.push(route);
    await tester.pumpAndSettle();
  }

  testWidgets('pops every route back to the root when none objects',
      (tester) async {
    final navigator = await pumpRoot(tester);
    await push(tester, page('a'));
    await push(tester, page('b'));

    await popToRootRespectingPopScopes(navigator);
    await tester.pumpAndSettle();

    expect(find.text('root'), findsOneWidget);
    expect(find.text('a'), findsNothing);
    expect(find.text('b'), findsNothing);
    expect(navigator.canPop(), isFalse);
  });

  testWidgets('does nothing at the root', (tester) async {
    final navigator = await pumpRoot(tester);

    await popToRootRespectingPopScopes(navigator);
    await tester.pumpAndSettle();

    expect(find.text('root'), findsOneWidget);
  });

  testWidgets('stops at a route that vetoes, keeping it and what is below',
      (tester) async {
    final navigator = await pumpRoot(tester);
    final canPop = ValueNotifier(false);
    addTearDown(canPop.dispose);
    var vetoes = 0;
    final belowGuard = page('a');
    final guard = MaterialPageRoute<void>(
      builder: (context) => GuardPage(
        canPop: canPop,
        onVetoed: () => vetoes++,
      ),
    );
    await push(tester, belowGuard);
    await push(tester, guard);
    await push(tester, page('c'));

    // Returns (no endless loop even though maybePop reports true on a veto).
    await popToRootRespectingPopScopes(navigator);
    await tester.pumpAndSettle();

    expect(find.text('guard'), findsOneWidget);
    expect(find.text('c'), findsNothing);
    expect(guard.isCurrent, isTrue);
    expect(belowGuard.isActive, isTrue);
    expect(vetoes, 1);

    // Once the route allows it, the same call reaches the root.
    canPop.value = true;
    await tester.pump();
    await popToRootRespectingPopScopes(navigator);
    await tester.pumpAndSettle();

    expect(find.text('root'), findsOneWidget);
    expect(guard.isActive, isFalse);
    expect(belowGuard.isActive, isFalse);
    expect(vetoes, 1);
  });
}
