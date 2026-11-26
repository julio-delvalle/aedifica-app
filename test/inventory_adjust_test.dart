// Offline, deterministic tests for M2.3 (manual inventory adjustments).
// Widget flows use the shared fakes; the repository's catalog query and its
// adjust_inventory RPC call are checked against an in-memory HTTP client, and
// one end-to-end flow records every HTTP request the UI causes to prove it
// never writes to the inventory tables directly.

import 'dart:convert';

import 'package:camera_test_app/data/inventory_repository.dart';
import 'package:camera_test_app/ui/inventory/inventory_adjust_controller.dart';
import 'package:camera_test_app/ui/inventory/inventory_adjust_page.dart';
import 'package:camera_test_app/ui/inventory/inventory_page.dart';
import 'package:camera_test_app/ui/pop_to_root.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'support/inventory_fakes.dart';

const heldBrick2x4 = InventoryItem(
  partNumber: '3001',
  quantity: 12,
  name: 'Brick 2 x 4',
  imagePath: 'parts/3001.png',
);
const heldBrick2x2 = InventoryItem(
  partNumber: '3003',
  quantity: 3,
  name: 'Brick 2 x 2',
  imagePath: null,
);
const catalogBrick2x4 = CatalogPart(
  partNumber: '3001',
  name: 'Brick 2 x 4',
  imagePath: 'parts/3001.png',
);
// Present in public.parts but mapped to no detector class.
const catalogPlate1x2 = CatalogPart(
  partNumber: '3023',
  name: 'Plate 1 x 2',
  imagePath: 'parts/3023.png',
);

Widget partImage(BuildContext context, String? imagePath) =>
    const Icon(Icons.extension);

Widget buildInventoryPage(
  InventoryRepository repository,
  FakeAuthUserSource auth,
) {
  return MaterialApp(
    home: InventoryPage(
      repository: repository,
      authUserSource: auth,
      partImageBuilder: partImage,
    ),
  );
}

/// Opens «Mi inventario» holding [items], then the adjustment screen.
Future<void> openAdjustFromInventory(
  WidgetTester tester,
  FakeInventoryRepository repository, {
  List<InventoryItem> items = const [heldBrick2x4, heldBrick2x2],
  String? tapRowPartNumber,
}) async {
  await tester.pumpWidget(
    buildInventoryPage(repository, FakeAuthUserSource('u1')),
  );
  repository.pending.single.complete(items);
  await tester.pump();
  if (tapRowPartNumber == null) {
    await tester.tap(find.text('Ajustar'));
  } else {
    // M2.6: a row opens the part detail; «Ajustar cantidad» opens the
    // same M2.3 adjustment screen for that part.
    await tester.tap(find.text('Ref. $tapRowPartNumber'));
    await tester.pumpAndSettle();
    await tester.tap(find.widgetWithText(OutlinedButton, 'Ajustar cantidad'));
  }
  await tester.pumpAndSettle();
}

/// Filters the listed catalog by [query] and picks [pickPartNumber].
Future<void> searchAndPick(
  WidgetTester tester,
  String query,
  String pickPartNumber,
) async {
  await tester.enterText(find.byType(TextField), query);
  await tester.pump();
  await tester.tap(find.text('Pieza $pickPartNumber'));
  await tester.pump();
}

Future<void> enterChange(
  WidgetTester tester, {
  required bool remove,
  required String amount,
}) async {
  if (remove) {
    await tester.tap(find.text('Quitar'));
    await tester.pump();
  }
  await tester.enterText(find.widgetWithText(TextField, 'Cantidad'), amount);
  await tester.pump();
}

Future<void> reviewAndConfirm(WidgetTester tester) async {
  final review = find.text('Revisar cambio');
  await tester.ensureVisible(review);
  await tester.tap(review);
  await tester.pumpAndSettle();
  await tester.tap(find.widgetWithText(ElevatedButton, 'Confirmar'));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 300));
}

/// The AppBar of the part detail for [partNumber] (M2.6).
Finder detailTitle(String partNumber) =>
    find.widgetWithText(AppBar, 'Pieza $partNumber');

ElevatedButton reviewButton(WidgetTester tester) =>
    tester.widget<ElevatedButton>(find.byType(ElevatedButton));

ModalRoute<Object?> adjustRoute(WidgetTester tester) =>
    ModalRoute.of(tester.element(find.byType(InventoryAdjustPage)))!;

/// A publishable-key client whose HTTP traffic is served by [handler].
///
/// Token auto-refresh is off: by default GoTrueClient starts a periodic
/// 10-second Timer on construction, even with no session, which these tests
/// never need. Callers must still dispose the client.
SupabaseClient fakeClient(
  Future<http.Response> Function(http.Request request) handler,
) {
  return SupabaseClient(
    'https://example.supabase.co',
    'test-publishable-key',
    httpClient: MockClient(handler),
    authOptions: const AuthClientOptions(autoRefreshToken: false),
  );
}

http.Response jsonResponse(
  http.Request request,
  Object body, {
  int status = 200,
}) {
  return http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
    request: request,
  );
}

void main() {
  group('Adjustment flow', () {
    testWidgets('lists the catalog, adds units and re-reads the inventory',
        (tester) async {
      final repository = FakeInventoryRepository()
        ..catalog = const [catalogBrick2x4, catalogPlate1x2];
      await openAdjustFromInventory(tester, repository);

      // The whole catalog is listed before typing, read once.
      expect(repository.catalogCalls, 1);
      expect(repository.searches, isEmpty);
      await tester.enterText(find.byType(TextField), '30');
      await tester.pump();
      expect(find.text('Pieza 3001'), findsOneWidget);
      expect(find.text('Tienes 12'), findsOneWidget);
      // A catalog part the user doesn't hold (and no detector knows).
      expect(find.text('Plate 1 x 2'), findsOneWidget);
      expect(find.text('Tienes 0'), findsOneWidget);

      await tester.tap(find.text('Pieza 3001'));
      await tester.pump();
      await enterChange(tester, remove: false, amount: '3');
      expect(find.text('Cambio: +3 · Inventario: 12 → 15'), findsOneWidget);

      await tester.tap(find.text('Revisar cambio'));
      await tester.pumpAndSettle();
      expect(find.text('Confirmar cambio'), findsOneWidget);
      expect(find.text('Pieza 3001 · Brick 2 x 4'), findsOneWidget);
      expect(find.text('Agregar 3 (+3)'), findsOneWidget);
      expect(find.text('Inventario: 12 → 15'), findsOneWidget);
      expect(repository.adjustments, isEmpty);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Confirmar'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 300));
      expect(repository.adjustments, [const AdjustCall('3001', 3)]);
      // No success until the RPC answers.
      expect(find.textContaining('Inventario actualizado'), findsNothing);
      expect(repository.calls, ['u1']);

      repository.pendingAdjustments.single.complete(15);
      await tester.pumpAndSettle();

      expect(find.text('Mi inventario'), findsOneWidget);
      expect(
        find.text(
          'Inventario actualizado: pieza 3001 (+3), ahora tienes 15.',
        ),
        findsOneWidget,
      );
      expect(repository.calls, ['u1', 'u1']);

      repository.pending.last.complete([
        const InventoryItem(
          partNumber: '3001',
          quantity: 15,
          name: 'Brick 2 x 4',
          imagePath: null,
        ),
      ]);
      // The screen is idle here (nothing animating), so a single pump() only
      // flushes the refresh's microtask; the frame it schedules is drawn by
      // the next pump. pumpAndSettle() pumps until no frame is pending.
      await tester.pumpAndSettle();
      expect(find.text('×15'), findsOneWidget);
    });

    testWidgets('removes units from a part picked in the inventory list',
        (tester) async {
      final repository = FakeInventoryRepository();
      await openAdjustFromInventory(
        tester,
        repository,
        tapRowPartNumber: '3003',
      );

      expect(find.text('Ajustar inventario'), findsOneWidget);
      expect(find.text('Pieza 3003 · Tienes 3'), findsOneWidget);
      expect(repository.searches, isEmpty);

      await enterChange(tester, remove: true, amount: '2');
      expect(find.text('Cambio: −2 · Inventario: 3 → 1'), findsOneWidget);

      await tester.tap(find.text('Revisar cambio'));
      await tester.pumpAndSettle();
      expect(find.text('Quitar 2 (−2)'), findsOneWidget);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Confirmar'));
      await tester.pump();
      expect(repository.adjustments, [const AdjustCall('3003', -2)]);

      repository.pendingAdjustments.single.complete(1);
      await tester.pumpAndSettle();
      expect(
        find.text('Inventario actualizado: pieza 3003 (−2), ahora tienes 1.'),
        findsOneWidget,
      );
      // Back on the part detail, which re-reads its balance and history;
      // «Mi inventario» re-reads when the detail is closed.
      expect(detailTitle('3003'), findsOneWidget);
      expect(repository.itemCalls, ['3003', '3003']);
      expect(repository.calls, ['u1']);
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(repository.calls, ['u1', 'u1']);
    });

    testWidgets('cancelling the review sends nothing', (tester) async {
      final repository = FakeInventoryRepository();
      await openAdjustFromInventory(
        tester,
        repository,
        tapRowPartNumber: '3001',
      );
      await enterChange(tester, remove: false, amount: '1');

      await tester.tap(find.text('Revisar cambio'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();

      expect(repository.adjustments, isEmpty);
      expect(find.text('Ajustar inventario'), findsOneWidget);
    });

    testWidgets('rejects a zero or missing amount before sending',
        (tester) async {
      final repository = FakeInventoryRepository();
      await openAdjustFromInventory(
        tester,
        repository,
        tapRowPartNumber: '3001',
      );

      expect(reviewButton(tester).onPressed, isNull);

      await enterChange(tester, remove: false, amount: '0');
      expect(
        find.text('Ingresa un número entero mayor que cero.'),
        findsOneWidget,
      );
      expect(reviewButton(tester).onPressed, isNull);

      // Only digits are accepted, so a sign or decimal can't be typed.
      await enterChange(tester, remove: false, amount: '-4.5');
      expect(find.text('Cantidad'), findsOneWidget);
      expect(
        tester
            .widget<TextField>(find.widgetWithText(TextField, 'Cantidad'))
            .controller!
            .text,
        '45',
      );
      expect(repository.adjustments, isEmpty);
    });

    testWidgets('blocks removing more units than the loaded balance',
        (tester) async {
      final repository = FakeInventoryRepository();
      await openAdjustFromInventory(
        tester,
        repository,
        tapRowPartNumber: '3003',
      );

      await enterChange(tester, remove: true, amount: '5');
      expect(
          find.text('Solo tienes 3 unidades de esta pieza.'), findsOneWidget);
      expect(reviewButton(tester).onPressed, isNull);
      expect(repository.adjustments, isEmpty);
    });

    testWidgets('shows server rejections and allows a manual retry only',
        (tester) async {
      final repository = FakeInventoryRepository();
      await openAdjustFromInventory(
        tester,
        repository,
        tapRowPartNumber: '3003',
      );
      await enterChange(tester, remove: true, amount: '2');
      await reviewAndConfirm(tester);

      repository.pendingAdjustments.single.completeError(
        const InventoryAdjustmentException(
          InventoryAdjustmentFailure.insufficientStock,
        ),
      );
      await tester.pump();

      expect(
        find.text(
          'No tienes suficientes unidades de esta pieza para quitar esa '
          'cantidad. Tu inventario no cambió.',
        ),
        findsOneWidget,
      );
      expect(find.textContaining('InventoryAdjustmentException'), findsNothing);
      expect(find.text('Ajustar inventario'), findsOneWidget);
      expect(find.textContaining('Inventario actualizado'), findsNothing);
      await tester.pump(const Duration(seconds: 5));
      expect(repository.adjustments, hasLength(1));
      expect(reviewButton(tester).onPressed, isNotNull);

      await reviewAndConfirm(tester);
      expect(repository.adjustments, hasLength(2));
    });

    testWidgets('an uncertain outcome is never resent automatically',
        (tester) async {
      final repository = FakeInventoryRepository();
      await openAdjustFromInventory(
        tester,
        repository,
        tapRowPartNumber: '3001',
      );
      await enterChange(tester, remove: false, amount: '2');
      await reviewAndConfirm(tester);

      repository.pendingAdjustments.single.completeError(
        const InventoryAdjustmentException(
          InventoryAdjustmentFailure.uncertain,
        ),
      );
      await tester.pump();

      expect(
        find.text(
            'No pudimos confirmar el cambio por un problema de conexión.'),
        findsOneWidget,
      );
      expect(find.textContaining('podría haberse aplicado'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      expect(repository.adjustments, hasLength(1));

      // Retrying is the user's call, and the review says so.
      final review = find.text('Revisar cambio');
      await tester.ensureVisible(review);
      await tester.tap(review);
      await tester.pumpAndSettle();
      expect(
        find.text(
          'El intento anterior podría haberse aplicado. Si confirmas, se '
          'enviará un cambio nuevo.',
        ),
        findsOneWidget,
      );
      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();

      // "Ver mi inventario" goes back (to the part detail it was opened
      // from), which re-reads the server's balance.
      await tester.tap(find.text('Ver mi inventario'));
      await tester.pumpAndSettle();
      expect(detailTitle('3001'), findsOneWidget);
      expect(repository.itemCalls, ['3001', '3001']);
      expect(repository.adjustments, hasLength(1));
    });

    testWidgets('disables sending while a request is in flight',
        (tester) async {
      final repository = FakeInventoryRepository();
      await openAdjustFromInventory(
        tester,
        repository,
        tapRowPartNumber: '3001',
      );
      await enterChange(tester, remove: false, amount: '1');
      await reviewAndConfirm(tester);

      expect(repository.adjustments, hasLength(1));
      expect(reviewButton(tester).onPressed, isNull);
      expect(find.text('Revisar cambio'), findsNothing);

      await tester.tap(find.byType(ElevatedButton), warnIfMissed: false);
      await tester.pump();
      expect(repository.adjustments, hasLength(1));
      expect(find.text('Confirmar cambio'), findsNothing);
    });

    testWidgets('blocks leaving while the RPC is pending, then returns',
        (tester) async {
      final repository = FakeInventoryRepository();
      await openAdjustFromInventory(
        tester,
        repository,
        tapRowPartNumber: '3001',
      );
      await enterChange(tester, remove: false, amount: '3');
      await reviewAndConfirm(tester);
      expect(repository.adjustments, [const AdjustCall('3001', 3)]);
      // A popped route stops being current at once, even while its exit
      // animation still paints it, so this doesn't depend on timing.
      final formRoute = adjustRoute(tester);

      // AppBar back button.
      await tester.pageBack();
      await tester.pump();
      expect(formRoute.isCurrent, isTrue);
      expect(find.text('Espera a que termine el ajuste.'), findsOneWidget);

      // System back (Android button or gesture).
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(formRoute.isCurrent, isTrue);
      expect(find.text('Ajustar inventario'), findsOneWidget);

      expect(repository.adjustments, hasLength(1));
      // No re-read of the inventory before the RPC has answered.
      expect(repository.calls, ['u1']);

      // The server now holds 15.
      repository.balances['3001'] = const InventoryItem(
        partNumber: '3001',
        quantity: 15,
        name: 'Brick 2 x 4',
        imagePath: null,
      );
      repository.pendingAdjustments.single.complete(15);
      await tester.pumpAndSettle();
      expect(detailTitle('3001'), findsOneWidget);
      expect(
        find.text('Inventario actualizado: pieza 3001 (+3), ahora tienes 15.'),
        findsOneWidget,
      );
      expect(find.text('Existencias: 15'), findsOneWidget);
      expect(repository.itemCalls, ['3001', '3001']);

      // Closing the detail re-reads «Mi inventario».
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(repository.calls, ['u1', 'u1']);
      repository.pending.last.complete([
        const InventoryItem(
          partNumber: '3001',
          quantity: 15,
          name: 'Brick 2 x 4',
          imagePath: null,
        ),
        heldBrick2x2,
      ]);
      await tester.pumpAndSettle();
      expect(find.text('×15'), findsOneWidget);
      expect(find.text('×12'), findsNothing);
      expect(repository.adjustments, hasLength(1));
    });

    testWidgets('allows leaving once a pending adjustment fails',
        (tester) async {
      final repository = FakeInventoryRepository();
      await openAdjustFromInventory(
        tester,
        repository,
        tapRowPartNumber: '3003',
      );
      await enterChange(tester, remove: true, amount: '2');
      await reviewAndConfirm(tester);
      final formRoute = adjustRoute(tester);

      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(formRoute.isCurrent, isTrue);

      repository.pendingAdjustments.single.completeError(
        const InventoryAdjustmentException(
          InventoryAdjustmentFailure.rejected,
        ),
      );
      await tester.pump();
      expect(
        find.textContaining('No se pudo aplicar el cambio'),
        findsOneWidget,
      );
      expect(find.text('Ajustar inventario'), findsOneWidget);

      await tester.binding.handlePopRoute();
      await tester.pumpAndSettle();
      expect(detailTitle('3003'), findsOneWidget);
      expect(find.textContaining('Inventario actualizado'), findsNothing);
      expect(repository.itemCalls, ['3003', '3003']);
      expect(repository.adjustments, hasLength(1));
    });

    testWidgets('re-tapping the tab (pop to root) waits for a pending RPC',
        (tester) async {
      final repository = FakeInventoryRepository();
      await openAdjustFromInventory(
        tester,
        repository,
        tapRowPartNumber: '3001',
      );
      await enterChange(tester, remove: false, amount: '2');
      await reviewAndConfirm(tester);
      final formRoute = adjustRoute(tester);
      final navigator = tester.state<NavigatorState>(find.byType(Navigator));

      // What the bottom bar runs when the selected tab is tapped again.
      await popToRootRespectingPopScopes(navigator);
      await tester.pump();

      expect(formRoute.isCurrent, isTrue);
      expect(find.text('Ajustar inventario'), findsOneWidget);
      expect(find.text('Espera a que termine el ajuste.'), findsOneWidget);
      expect(repository.adjustments, hasLength(1));
      expect(repository.calls, ['u1']);

      repository.pendingAdjustments.single.completeError(
        const InventoryAdjustmentException(
          InventoryAdjustmentFailure.rejected,
        ),
      );
      await tester.pump();

      // With the request settled, popping to the root works again.
      await popToRootRespectingPopScopes(navigator);
      await tester.pumpAndSettle();
      expect(formRoute.isActive, isFalse);
      expect(find.text('Mi inventario'), findsOneWidget);
      expect(repository.calls, ['u1', 'u1']);
      expect(repository.adjustments, hasLength(1));
    });

    testWidgets('the AppBar back button works again after a failure',
        (tester) async {
      final repository = FakeInventoryRepository();
      await openAdjustFromInventory(
        tester,
        repository,
        tapRowPartNumber: '3001',
      );
      await enterChange(tester, remove: false, amount: '1');
      await reviewAndConfirm(tester);

      repository.pendingAdjustments.single.completeError(
        const InventoryAdjustmentException(
          InventoryAdjustmentFailure.uncertain,
        ),
      );
      await tester.pump();

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(detailTitle('3001'), findsOneWidget);
      expect(repository.itemCalls, ['3001', '3001']);
      expect(repository.adjustments, hasLength(1));
    });

    testWidgets('says when no catalog part matches and retries a failed load',
        (tester) async {
      var attempts = 0;
      final repository = FakeInventoryRepository()
        ..catalogHandler = () async {
          attempts++;
          if (attempts == 1) throw Exception('offline');
          return const [catalogBrick2x4, catalogPlate1x2];
        };
      await openAdjustFromInventory(tester, repository);

      expect(
          find.textContaining('No se pudo cargar el catálogo'), findsOneWidget);
      expect(find.textContaining('offline'), findsNothing);
      await tester.tap(find.widgetWithText(ElevatedButton, 'Reintentar'));
      await tester.pumpAndSettle();
      expect(attempts, 2);
      expect(find.text('Pieza 3001'), findsOneWidget);
      expect(find.text('Pieza 3023'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '99999');
      await tester.pump();
      expect(find.textContaining('Ninguna pieza del catálogo coincide'),
          findsOneWidget);
      expect(
          find.textContaining('Solo se pueden ajustar piezas'), findsOneWidget);
      expect(repository.searches, isEmpty);
    });

    testWidgets('filters by name or number; clearing lists everything again',
        (tester) async {
      final repository = FakeInventoryRepository()
        ..catalog = const [catalogBrick2x4, catalogPlate1x2];
      await openAdjustFromInventory(tester, repository);

      await tester.enterText(find.byType(TextField), 'brick');
      await tester.pump();
      expect(find.text('Pieza 3001'), findsOneWidget);
      expect(find.text('Pieza 3023'), findsNothing);

      await tester.enterText(find.byType(TextField), 'Plate 1x2');
      await tester.pump();
      expect(find.text('Pieza 3023'), findsOneWidget);
      expect(find.text('Pieza 3001'), findsNothing);

      await tester.tap(find.byTooltip('Borrar búsqueda'));
      await tester.pump();
      expect(find.text('Pieza 3001'), findsOneWidget);
      expect(find.text('Pieza 3023'), findsOneWidget);

      await searchAndPick(tester, '3023', '3023');
      expect(find.text('Pieza 3023 · Tienes 0'), findsOneWidget);
      expect(repository.catalogCalls, 1);
    });

    testWidgets('without a session invites the user to sign in',
        (tester) async {
      final repository = FakeInventoryRepository();
      await tester.pumpWidget(
        MaterialApp(
          home: InventoryAdjustPage(
            repository: repository,
            authUserSource: FakeAuthUserSource(null),
            partImageBuilder: partImage,
            initialPart: catalogBrick2x4,
          ),
        ),
      );

      expect(
        find.text('¡Para ajustar tu inventario, debes iniciar sesión!'),
        findsOneWidget,
      );
      expect(find.text('Revisar cambio'), findsNothing);
      expect(repository.adjustments, isEmpty);
    });

    testWidgets('signing out mid-adjustment clears the form', (tester) async {
      final repository = FakeInventoryRepository();
      final auth = FakeAuthUserSource('u1');
      await tester.pumpWidget(
        MaterialApp(
          home: InventoryAdjustPage(
            repository: repository,
            authUserSource: auth,
            partImageBuilder: partImage,
            initialPart: catalogBrick2x4,
            currentQuantities: const {'3001': 12},
          ),
        ),
      );
      await enterChange(tester, remove: false, amount: '4');

      auth.emit(null);
      await tester.pump();
      expect(
        find.text('¡Para ajustar tu inventario, debes iniciar sesión!'),
        findsOneWidget,
      );

      auth.emit('u2');
      await tester.pump();
      expect(find.byType(TextField), findsOneWidget);
      expect(find.text('Buscar pieza'), findsOneWidget);
      expect(repository.adjustments, isEmpty);
    });
  });

  group('InventoryAdjustController', () {
    test('ignores a second submit while the first is in flight', () async {
      final repository = FakeInventoryRepository();
      final controller = InventoryAdjustController(
        repository: repository,
        authUserSource: FakeAuthUserSource('u1'),
        initialPart: catalogBrick2x4,
        currentQuantities: const {'3001': 12},
      )..start();
      addTearDown(controller.dispose);
      controller.setAmountText('2');

      final first = controller.submit();
      final second = controller.submit();
      expect(repository.adjustments, [const AdjustCall('3001', 2)]);
      expect(await second, isNull);

      repository.pendingAdjustments.single.complete(14);
      final result = await first;
      expect(result!.newQuantity, 14);
      expect(result.quantityChange, 2);
      expect(controller.isSubmitting, isFalse);
    });

    test('does not call the RPC without a session', () async {
      final repository = FakeInventoryRepository();
      final controller = InventoryAdjustController(
        repository: repository,
        authUserSource: FakeAuthUserSource(null),
        initialPart: catalogBrick2x4,
      )..start();
      addTearDown(controller.dispose);
      controller.setAmountText('2');

      expect(await controller.submit(), isNull);
      expect(controller.submitFailure, InventoryAdjustmentFailure.signedOut);
      expect(repository.adjustments, isEmpty);
    });

    test('builds a signed delta from direction and amount', () {
      final controller = InventoryAdjustController(
        repository: FakeInventoryRepository(),
        authUserSource: FakeAuthUserSource('u1'),
        initialPart: catalogPlate1x2,
      )..start();
      addTearDown(controller.dispose);

      controller.setAmountText('7');
      expect(controller.quantityChange, 7);
      controller.setDirection(AdjustDirection.remove);
      expect(controller.quantityChange, -7);
      // Balance unknown: the server decides whether there is enough.
      expect(controller.inputIssue, isNull);
      expect(controller.projectedQuantity, isNull);

      controller.setAmountText('2147483648');
      expect(controller.inputIssue, AdjustInputIssue.invalidAmount);
    });
  });

  group('InventoryRepository.searchParts', () {
    test('queries public.parts by part_number, ordered and limited', () async {
      final requests = <http.Request>[];
      final client = fakeClient((request) async {
        requests.add(request);
        return jsonResponse(request, [
          {'part_number': '3023', 'name': 'Plate 1 x 2', 'image_path': null},
        ]);
      });
      addTearDown(client.dispose);

      final parts =
          await InventoryRepository(client: client).searchParts(' 302 ');

      final url = requests.single.url;
      expect(requests.single.method, 'GET');
      expect(url.path, '/rest/v1/parts');
      expect(url.queryParameters, {
        'select': 'part_number,name,image_path',
        'part_number': 'ilike.%302%',
        'order': 'part_number.asc.nullslast',
        'limit': '20',
      });
      expect(parts.single.partNumber, '3023');
      expect(parts.single.name, 'Plate 1 x 2');
    });

    test('escapes LIKE wildcards and skips blank queries', () async {
      final requests = <http.Request>[];
      final client = fakeClient((request) async {
        requests.add(request);
        return jsonResponse(request, []);
      });
      addTearDown(client.dispose);
      final repository = InventoryRepository(client: client);

      expect(await repository.searchParts('   '), isEmpty);
      expect(requests, isEmpty);

      await repository.searchParts(r'3_0%1*');
      expect(requests.single.url.queryParameters['part_number'],
          r'ilike.%3\_0\%1%');
    });
  });

  group('InventoryRepository.adjustInventory', () {
    test('calls adjust_inventory with exactly the two RPC parameters',
        () async {
      final requests = <http.Request>[];
      final client = fakeClient((request) async {
        requests.add(request);
        return jsonResponse(request, [
          {'transaction_id': 't-1', 'new_quantity': 5},
        ]);
      });
      addTearDown(client.dispose);
      final repository = InventoryRepository(client: client);

      expect(await repository.adjustInventory('3001', 3), 5);
      expect(await repository.adjustInventory('3003', -2), 5);

      expect(requests.map((r) => r.method), ['POST', 'POST']);
      expect(
        requests.map((r) => r.url.path),
        everyElement('/rest/v1/rpc/adjust_inventory'),
      );
      expect(jsonDecode(requests[0].body), {
        'p_part_number': '3001',
        'p_quantity_change': 3,
      });
      expect(jsonDecode(requests[1].body), {
        'p_part_number': '3003',
        'p_quantity_change': -2,
      });
    });

    test('never sends a zero change', () async {
      final requests = <http.Request>[];
      final client = fakeClient((request) async {
        requests.add(request);
        return jsonResponse(request, []);
      });
      addTearDown(client.dispose);

      await expectLater(
        InventoryRepository(client: client).adjustInventory('3001', 0),
        throwsA(isA<InventoryAdjustmentException>().having(
          (e) => e.failure,
          'failure',
          InventoryAdjustmentFailure.invalidQuantity,
        )),
      );
      expect(requests, isEmpty);
    });

    Future<InventoryAdjustmentFailure> failureFor(
      Future<http.Response> Function(http.Request request) handler,
    ) async {
      final client = fakeClient(handler);
      addTearDown(client.dispose);
      try {
        await InventoryRepository(client: client).adjustInventory('3001', -1);
      } on InventoryAdjustmentException catch (error) {
        return error.failure;
      }
      fail('adjustInventory should have thrown');
    }

    Future<http.Response> Function(http.Request) pgError(
      String code,
      String message, {
      int status = 400,
    }) {
      return (request) async => jsonResponse(
            request,
            {'code': code, 'message': message, 'details': null, 'hint': null},
            status: status,
          );
    }

    test('maps the RPC exceptions to user-facing failures', () async {
      expect(
        await failureFor(
            pgError('P0001', 'insufficient inventory for this part')),
        InventoryAdjustmentFailure.insufficientStock,
      );
      expect(
        await failureFor(pgError('P0001', 'unknown part_number')),
        InventoryAdjustmentFailure.unknownPart,
      );
      expect(
        await failureFor(pgError('P0001', 'authentication required')),
        InventoryAdjustmentFailure.signedOut,
      );
      expect(
        await failureFor(
          pgError('P0001', 'quantity_change must be a non-zero integer'),
        ),
        InventoryAdjustmentFailure.invalidQuantity,
      );
      expect(
        await failureFor(pgError(
          '42501',
          'permission denied for function adjust_inventory',
          status: 401,
        )),
        InventoryAdjustmentFailure.signedOut,
      );
      expect(
        await failureFor(pgError('22003', 'integer out of range')),
        InventoryAdjustmentFailure.rejected,
      );
    });

    test('treats missing or non-PostgREST answers as uncertain', () async {
      expect(
        await failureFor((request) async => http.Response(
              '<html>Bad gateway</html>',
              502,
              request: request,
            )),
        InventoryAdjustmentFailure.uncertain,
      );
      expect(
        await failureFor(
          (request) async => throw http.ClientException('connection reset'),
        ),
        InventoryAdjustmentFailure.uncertain,
      );
    });
  });

  testWidgets('the UI only reads tables and writes through the RPC',
      (tester) async {
    final requests = <http.Request>[];
    var adjusted = false;
    // Built and disposed in the real async zone: SupabaseClient spawns a JSON
    // isolate, and awaiting its shutdown under the widget tester's fake
    // clock never completes. addTearDown would also run too late, after the
    // pending-timer check.
    final client = (await tester.runAsync(
      () async => fakeClient((request) async {
        requests.add(request);
        switch (request.url.path) {
          case '/rest/v1/user_inventory':
            return jsonResponse(request, [
              {
                'part_number': '3001',
                'quantity': adjusted ? 14 : 12,
                'parts': {'name': 'Brick 2 x 4', 'image_path': null},
              },
            ]);
          case '/rest/v1/parts':
            return jsonResponse(request, [
              {
                'part_number': '3023',
                'name': 'Plate 1 x 2',
                'image_path': null,
              },
            ]);
          case '/rest/v1/rpc/adjust_inventory':
            adjusted = true;
            return jsonResponse(request, [
              {'transaction_id': 't-1', 'new_quantity': 14},
            ]);
        }
        return jsonResponse(request, {'message': 'unexpected'}, status: 404);
      }),
    ))!;

    try {
      await tester.pumpWidget(buildInventoryPage(
        InventoryRepository(client: client),
        FakeAuthUserSource('u1'),
      ));
      await tester.pumpAndSettle();
      expect(find.text('×12'), findsOneWidget);

      await tester.tap(find.text('Ajustar'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '3023');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pieza 3023'));
      await tester.pump();
      await enterChange(tester, remove: false, amount: '2');
      await reviewAndConfirm(tester);
      await tester.pumpAndSettle();

      expect(find.textContaining('ahora tienes 14'), findsOneWidget);
      expect(find.text('×14'), findsOneWidget);

      final calls = requests.map((r) => '${r.method} ${r.url.path}').toList();
      expect(calls, [
        'GET /rest/v1/user_inventory',
        'GET /rest/v1/parts',
        'POST /rest/v1/rpc/adjust_inventory',
        'GET /rest/v1/user_inventory',
      ]);
      for (final request in requests) {
        final path = request.url.path;
        if (path == '/rest/v1/rpc/adjust_inventory') continue;
        expect(request.method, 'GET', reason: '$path must only be read');
        expect(path, isNot(contains('inventory_transactions')));
      }
      final rpcBody = jsonDecode(requests[2].body) as Map<String, dynamic>;
      expect(
        rpcBody.keys,
        unorderedEquals(['p_part_number', 'p_quantity_change']),
      );
      expect(requests[2].headers['Authorization'], isNot(contains('service')));
    } finally {
      // Unmount first so no page still holds the client, then release it.
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(client.dispose);
    }
  });
}
