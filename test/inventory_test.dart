// Offline, deterministic tests for the M2.2 inventory view. Nothing here
// calls Supabase.initialize or touches the network: the page gets a fake
// repository and a fake auth source, and the repository's query is checked
// against an in-memory HTTP client.

import 'dart:async';
import 'dart:convert';

import 'package:camera_test_app/data/auth_user_source.dart';
import 'package:camera_test_app/data/inventory_repository.dart';
import 'package:camera_test_app/ui/inventory/inventory_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

class FakeAuthUserSource implements AuthUserSource {
  FakeAuthUserSource(this.currentUserId);

  final _controller = StreamController<String?>.broadcast();

  @override
  String? currentUserId;

  @override
  Stream<String?> get userIdChanges => _controller.stream;

  void emit(String? userId) {
    currentUserId = userId;
    _controller.add(userId);
  }
}

/// Each call to [listInventory] gets its own completer, so tests decide
/// when (and how) every request finishes.
class FakeInventoryRepository implements InventoryRepository {
  final List<String> calls = [];
  final List<Completer<List<InventoryItem>>> pending = [];

  @override
  Future<List<InventoryItem>> listInventory(String userId) {
    calls.add(userId);
    final completer = Completer<List<InventoryItem>>();
    pending.add(completer);
    return completer.future;
  }
}

const brick2x4 = InventoryItem(
  partNumber: '3001',
  quantity: 12,
  name: 'Brick 2 x 4',
  imagePath: 'parts/3001.png',
);
const brick2x2 = InventoryItem(
  partNumber: '3003',
  quantity: 3,
  name: 'Brick 2 x 2',
  imagePath: null,
);
const unnamedPart = InventoryItem(
  partNumber: '3004',
  quantity: 1,
  name: null,
  imagePath: null,
);

Widget buildPage(FakeInventoryRepository repository, FakeAuthUserSource auth) {
  return MaterialApp(
    home: InventoryPage(
      repository: repository,
      authUserSource: auth,
      partImageBuilder: (context, imagePath) => const Icon(Icons.extension),
    ),
  );
}

void main() {
  group('InventoryPage', () {
    testWidgets('without a session invites the user to sign in',
        (tester) async {
      final repository = FakeInventoryRepository();
      await tester.pumpWidget(buildPage(repository, FakeAuthUserSource(null)));

      expect(
        find.text('¡Para ver tu inventario, debes iniciar sesión!'),
        findsOneWidget,
      );
      expect(find.widgetWithText(ElevatedButton, 'Iniciar sesión'),
          findsOneWidget);
      expect(repository.calls, isEmpty);
    });

    testWidgets('shows a loading indicator while the first load is pending',
        (tester) async {
      final repository = FakeInventoryRepository();
      await tester.pumpWidget(buildPage(repository, FakeAuthUserSource('u1')));

      expect(repository.calls, ['u1']);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      repository.pending.single.complete(const []);
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsNothing);
    });

    testWidgets('shows the empty state when the user holds no parts',
        (tester) async {
      final repository = FakeInventoryRepository();
      await tester.pumpWidget(buildPage(repository, FakeAuthUserSource('u1')));

      repository.pending.single.complete(const []);
      await tester.pump();

      expect(find.text('Tu inventario está vacío.'), findsOneWidget);
    });

    testWidgets('an empty inventory shows a failed refresh and can retry',
        (tester) async {
      final repository = FakeInventoryRepository();
      await tester.pumpWidget(buildPage(repository, FakeAuthUserSource('u1')));
      repository.pending.single.complete(const []);
      await tester.pump();

      await tester.tap(find.byTooltip('Actualizar'));
      await tester.pump();
      repository.pending.last.completeError(Exception('timeout'));
      await tester.pump();

      expect(find.text('No se pudo actualizar tu inventario.'), findsOneWidget);
      expect(find.text('Tu inventario está vacío.'), findsNothing);
      expect(find.textContaining('timeout'), findsNothing);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Reintentar'));
      await tester.pump();
      expect(repository.calls, ['u1', 'u1', 'u1']);

      repository.pending.last.complete([brick2x4]);
      await tester.pump();
      expect(find.text('No se pudo actualizar tu inventario.'), findsNothing);
      expect(find.text('×12'), findsOneWidget);
    });

    testWidgets('lists every part with its quantity in repository order',
        (tester) async {
      final repository = FakeInventoryRepository();
      await tester.pumpWidget(buildPage(repository, FakeAuthUserSource('u1')));

      repository.pending.single.complete([brick2x4, brick2x2, unnamedPart]);
      await tester.pump();

      expect(find.text('3 tipos de pieza · 16 unidades'), findsOneWidget);
      expect(find.text('Brick 2 x 4'), findsOneWidget);
      expect(find.text('Pieza 3001'), findsOneWidget);
      expect(find.text('×12'), findsOneWidget);
      expect(find.text('Brick 2 x 2'), findsOneWidget);
      expect(find.text('×3'), findsOneWidget);
      expect(find.text('Nombre no disponible'), findsOneWidget);
      expect(find.text('Pieza 3004'), findsOneWidget);

      final first = tester.getTopLeft(find.text('Pieza 3001')).dy;
      final second = tester.getTopLeft(find.text('Pieza 3003')).dy;
      final third = tester.getTopLeft(find.text('Pieza 3004')).dy;
      expect(first, lessThan(second));
      expect(second, lessThan(third));
    });

    testWidgets('shows an error with a retry that reloads the inventory',
        (tester) async {
      final repository = FakeInventoryRepository();
      await tester.pumpWidget(buildPage(repository, FakeAuthUserSource('u1')));

      repository.pending.single.completeError(Exception('network down'));
      await tester.pump();

      expect(find.text('No se pudo cargar tu inventario.'), findsOneWidget);
      expect(find.textContaining('network down'), findsNothing);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Reintentar'));
      await tester.pump();
      expect(repository.calls, ['u1', 'u1']);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      repository.pending.last.complete([brick2x4]);
      await tester.pump();
      expect(find.text('No se pudo cargar tu inventario.'), findsNothing);
      expect(find.text('×12'), findsOneWidget);
    });

    testWidgets('the refresh action reloads and keeps items if it fails',
        (tester) async {
      final repository = FakeInventoryRepository();
      await tester.pumpWidget(buildPage(repository, FakeAuthUserSource('u1')));
      repository.pending.single.complete([brick2x4]);
      await tester.pump();

      await tester.tap(find.byTooltip('Actualizar'));
      await tester.pump();
      expect(repository.calls, ['u1', 'u1']);

      repository.pending.last.complete([brick2x4, brick2x2]);
      await tester.pump();
      expect(find.text('×3'), findsOneWidget);

      await tester.tap(find.byTooltip('Actualizar'));
      await tester.pump();
      repository.pending.last.completeError(Exception('timeout'));
      await tester.pump();

      expect(find.text('×12'), findsOneWidget);
      expect(find.text('×3'), findsOneWidget);
      expect(find.textContaining('No se pudo actualizar'), findsOneWidget);
    });

    testWidgets('pull-to-refresh reloads the inventory', (tester) async {
      final repository = FakeInventoryRepository();
      await tester.pumpWidget(buildPage(repository, FakeAuthUserSource('u1')));
      repository.pending.single.complete([brick2x4]);
      await tester.pump();

      await tester.fling(find.text('Brick 2 x 4'), const Offset(0, 400), 1000);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(repository.calls, ['u1', 'u1']);

      repository.pending.last.complete([brick2x2]);
      await tester.pumpAndSettle();
      expect(find.text('Brick 2 x 4'), findsNothing);
      expect(find.text('Brick 2 x 2'), findsOneWidget);
    });

    testWidgets('clears the inventory on sign-out and on account switch',
        (tester) async {
      final repository = FakeInventoryRepository();
      final auth = FakeAuthUserSource('user-a');
      await tester.pumpWidget(buildPage(repository, auth));
      repository.pending.single.complete([brick2x4]);
      await tester.pump();
      expect(find.text('Brick 2 x 4'), findsOneWidget);

      auth.emit(null);
      await tester.pump();
      expect(find.text('Brick 2 x 4'), findsNothing);
      expect(
        find.text('¡Para ver tu inventario, debes iniciar sesión!'),
        findsOneWidget,
      );

      auth.emit('user-b');
      await tester.pump();
      expect(repository.calls, ['user-a', 'user-b']);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      repository.pending.last.complete([brick2x2]);
      await tester.pump();
      expect(find.text('Brick 2 x 2'), findsOneWidget);
      expect(find.text('Brick 2 x 4'), findsNothing);
    });

    testWidgets('drops a late response for the previous account',
        (tester) async {
      final repository = FakeInventoryRepository();
      final auth = FakeAuthUserSource('user-a');
      await tester.pumpWidget(buildPage(repository, auth));

      // user-a's load is still pending when the session switches.
      auth.emit('user-b');
      await tester.pump();
      expect(repository.calls, ['user-a', 'user-b']);

      repository.pending[1].complete([brick2x2]);
      await tester.pump();
      repository.pending[0].complete([brick2x4]);
      await tester.pump();

      expect(find.text('Brick 2 x 2'), findsOneWidget);
      expect(find.text('Brick 2 x 4'), findsNothing);
    });
  });

  group('InventoryItem.fromRow', () {
    test('reads quantity and the embedded part name/image', () {
      final item = InventoryItem.fromRow({
        'part_number': '3001',
        'quantity': 4,
        'parts': {'name': 'Brick 2 x 4', 'image_path': 'parts/3001.png'},
      });

      expect(item.partNumber, '3001');
      expect(item.quantity, 4);
      expect(item.name, 'Brick 2 x 4');
      expect(item.imagePath, 'parts/3001.png');
    });

    test('tolerates a missing part embed or a blank name', () {
      final missing =
          InventoryItem.fromRow({'part_number': '3003', 'quantity': 1});
      expect(missing.name, isNull);
      expect(missing.imagePath, isNull);

      final blank = InventoryItem.fromRow({
        'part_number': '3004',
        'quantity': 2,
        'parts': {'name': '  ', 'image_path': null},
      });
      expect(blank.name, isNull);
    });
  });

  group('InventoryRepository.listInventory', () {
    test('queries the user own positive balances ordered by part_number',
        () async {
      late Uri requested;
      final client = SupabaseClient(
        'https://example.supabase.co',
        'test-publishable-key',
        httpClient: MockClient((request) async {
          requested = request.url;
          return http.Response(
            jsonEncode([
              {
                'part_number': '3001',
                'quantity': 12,
                'parts': {'name': 'Brick 2 x 4', 'image_path': null},
              },
            ]),
            200,
            headers: {'content-type': 'application/json'},
            request: request,
          );
        }),
      );
      addTearDown(client.dispose);

      final items =
          await InventoryRepository(client: client).listInventory('user-a');

      expect(requested.path, '/rest/v1/user_inventory');
      expect(requested.queryParameters, {
        'select': 'part_number,quantity,parts(name,image_path)',
        'user_id': 'eq.user-a',
        'quantity': 'gt.0',
        'order': 'part_number.asc.nullslast',
      });
      expect(items.single.partNumber, '3001');
      expect(items.single.quantity, 12);
    });
  });
}
