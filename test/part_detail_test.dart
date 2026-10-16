// Offline tests for M2.6: part detail, movement history and undo of the
// latest addition (reverse_inventory_transaction). Repository requests are
// checked against an in-memory HTTP client; screens use the shared fakes.

import 'dart:async';
import 'dart:convert';

import 'package:camera_test_app/data/inventory_repository.dart';
import 'package:camera_test_app/ui/inventory/inventory_page.dart';
import 'package:camera_test_app/ui/inventory/part_detail_controller.dart';
import 'package:camera_test_app/ui/inventory/part_detail_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'support/inventory_fakes.dart';

const userA = 'u1';
const userB = 'u2';
const idM1 = '11111111-0000-4000-8000-000000000001';
const idM2 = '11111111-0000-4000-8000-000000000002';

const brick8 = InventoryItem(
  partNumber: '3001',
  quantity: 8,
  name: 'Brick 2 x 4',
  imagePath: null,
);

/// +5 then +3 (the latest addition), balance 8.
FakeInventoryRepository twoAdditions({int balance = 8}) {
  final repository = FakeInventoryRepository();
  repository.balances['3001'] = InventoryItem(
    partNumber: '3001',
    quantity: balance,
    name: 'Brick 2 x 4',
    imagePath: null,
  );
  repository.movements['3001'] = [
    movement(id: idM2, quantityChange: 3, minute: 2),
    movement(id: idM1, quantityChange: 5, minute: 1),
  ];
  return repository;
}

Widget partImage(BuildContext context, String? path) =>
    const Icon(Icons.extension);

late GlobalKey<NavigatorState> navigatorKey;

Future<void> pumpDetail(
  WidgetTester tester, {
  required FakeInventoryRepository repository,
  required FakeAuthUserSource auth,
  InventoryItem item = brick8,
  bool settle = true,
}) async {
  tester.view.physicalSize = const Size(900, 3200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  navigatorKey = GlobalKey<NavigatorState>();
  await tester.pumpWidget(MaterialApp(
    navigatorKey: navigatorKey,
    home: const Scaffold(body: Text('base')),
  ));
  navigatorKey.currentState!.push(MaterialPageRoute<void>(
    builder: (context) => PartDetailPage(
      item: item,
      repository: repository,
      authUserSource: auth,
      partImageBuilder: partImage,
    ),
  ));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }
}

Finder undoButton() =>
    find.widgetWithText(TextButton, 'Deshacer incorporación');

/// The history row [id] is shown as the undo candidate: its label and the
/// highlight (tile colour) together.
bool rowMarked(WidgetTester tester, String id) {
  final tile = find.byKey(ValueKey('movement-$id'));
  final labelled = find
      .descendant(
          of: tile,
          matching: find.textContaining('Última incorporación sin deshacer'))
      .evaluate()
      .isNotEmpty;
  final highlighted = tester
          .widget<ListTile>(
              find.descendant(of: tile, matching: find.byType(ListTile)))
          .tileColor !=
      null;
  expect(labelled, highlighted, reason: 'label and highlight go together');
  return labelled;
}

Future<void> confirmUndo(WidgetTester tester) async {
  await tester.tap(undoButton());
  await tester.pumpAndSettle();
  expect(find.widgetWithText(AlertDialog, 'Deshacer incorporación'),
      findsOneWidget);
  await tester.tap(find.widgetWithText(ElevatedButton, 'Deshacer'));
  await tester.pump();
}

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

http.Response jsonResponse(http.Request request, Object body,
    {int status = 200}) {
  return http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
    request: request,
  );
}

Map<String, Object?> row(
  String id,
  int quantity, {
  String source = 'manual',
  String createdAt = '2026-10-15T10:00:00.123456+00:00',
  String? reversalOf,
  Map<String, Object?>? original,
  List<Object?> reversals = const [],
}) =>
    {
      'id': id,
      'quantity_change': quantity,
      'source': source,
      'created_at': createdAt,
      'scan_id': null,
      'reversal_of': reversalOf,
      'original': original,
      'reversals': reversals,
    };

void main() {
  group('InventoryRepository (history and undo)', () {
    late List<http.Request> requests;

    InventoryRepository repositoryWith(
      Future<http.Response> Function(http.Request request) handler,
    ) {
      requests = [];
      final client = fakeClient((request) {
        requests.add(request);
        return handler(request);
      });
      addTearDown(client.dispose);
      return InventoryRepository(client: client);
    }

    test('getInventoryItem reads one balance row of the user', () async {
      final repository =
          repositoryWith((request) async => jsonResponse(request, [
                {
                  'part_number': '3001',
                  'quantity': 0,
                  'parts': {'name': 'Brick 2 x 4', 'image_path': null},
                }
              ]));
      final item = await repository.getInventoryItem('user-a', '3001');
      expect(item!.quantity, 0);
      expect(requests.single.url.path, '/rest/v1/user_inventory');
      expect(requests.single.url.queryParameters, {
        'select': 'part_number,quantity,parts(name,image_path)',
        'user_id': 'eq.user-a',
        'part_number': 'eq.3001',
      });
    });

    test(
        'listMovements: one keyset page, newest first, both reversal '
        'relations', () async {
      final repository = repositoryWith((request) async => jsonResponse(
            request,
            [
              row('r1', -3, source: 'reversal', reversalOf: 'm2', original: {
                'id': 'm2',
                'quantity_change': 3,
                'created_at': '2026-10-15T09:00:00+00:00',
              }),
              row('m2', 3, reversals: [
                {'id': 'r1'}
              ]),
              row('m1', 5, createdAt: '2026-10-15T08:00:00.5+00:00'),
            ],
          ));

      final page = await repository.listMovements('user-a', '3001', limit: 2);

      final query = requests.single.url.queryParameters;
      expect(requests.single.url.path, '/rest/v1/inventory_transactions');
      expect(
          query['select'],
          'id,quantity_change,source,created_at,scan_id,reversal_of,'
          'original:reversal_of(id,quantity_change,created_at),'
          'reversals:inventory_transactions!reversal_of(id)');
      expect(query['user_id'], 'eq.user-a');
      expect(query['part_number'], 'eq.3001');
      expect(query['order'], 'created_at.desc.nullslast,id.desc.nullslast');
      expect(query['limit'], '3', reason: 'limit + 1 to detect another page');
      expect(query.containsKey('or'), isFalse);

      expect(page.movements.map((m) => m.id), ['r1', 'm2']);
      expect(page.hasMore, isTrue);
      expect(page.next!.id, 'm2');
      expect(page.next!.createdAt, '2026-10-15T10:00:00.123456+00:00',
          reason: 'the server timestamp is reused verbatim');
      final reversal = page.movements[0];
      expect(reversal.reversalOf, 'm2');
      expect(reversal.originalQuantityChange, 3);
      expect(reversal.isReversed, isFalse);
      final original = page.movements[1];
      expect(original.isReversed, isTrue);
      expect(original.reversalId, 'r1');
    });

    test('listMovements after a cursor filters strictly older rows', () async {
      final repository =
          repositoryWith((request) async => jsonResponse(request, []));
      final page = await repository.listMovements(
        'user-a',
        '3001',
        after: const MovementCursor(
          createdAt: '2026-10-15T10:00:00.123456+00:00',
          id: 'm2',
        ),
      );
      expect(page.hasMore, isFalse);
      expect(
          requests.single.url.queryParameters['or'],
          '(created_at.lt."2026-10-15T10:00:00.123456+00:00",'
          'and(created_at.eq."2026-10-15T10:00:00.123456+00:00",id.lt.m2))');
      expect(requests.single.url.queryParameters['limit'], '21');
    });

    test('findLatestReversibleAddition asks the server over all history',
        () async {
      final repository = repositoryWith(
          (request) async => jsonResponse(request, [row('m1', 5)]));
      final latest =
          await repository.findLatestReversibleAddition('user-a', '3001');
      expect(latest!.id, 'm1');
      expect(requests.single.url.queryParameters, {
        'select': 'id,quantity_change,source,created_at,scan_id,reversal_of,'
            'original:reversal_of(id,quantity_change,created_at),'
            'reversals:inventory_transactions!reversal_of(id)',
        'user_id': 'eq.user-a',
        'part_number': 'eq.3001',
        // postgrest-dart quotes in-list values (verified against the local
        // PostgREST: same result as the unquoted form).
        'source': 'in.("manual","scan","sorter")',
        'quantity_change': 'gt.0',
        'reversals': 'is.null',
        'order': 'created_at.desc.nullslast,id.desc.nullslast',
        'limit': '1',
      });
    });

    test('findReversalOf looks the reversal up by reversal_of', () async {
      final repository =
          repositoryWith((request) async => jsonResponse(request, [
                {'id': 'r1'}
              ]));
      expect(await repository.findReversalOf('user-a', 'm2'), 'r1');
      expect(requests.single.url.queryParameters, {
        'select': 'id',
        'user_id': 'eq.user-a',
        'reversal_of': 'eq.m2',
      });
    });

    test('reverseTransaction sends only p_transaction_id and reads the row',
        () async {
      final repository =
          repositoryWith((request) async => jsonResponse(request, [
                {
                  'reversal_transaction_id': idM1,
                  'current_quantity': 5,
                  'already_reversed': false,
                }
              ]));
      final result = await repository.reverseTransaction(idM2);
      expect(result.reversalTransactionId, idM1);
      expect(result.currentQuantity, 5);
      expect(result.alreadyReversed, isFalse);
      expect(requests.single.method, 'POST');
      expect(requests.single.url.path,
          '/rest/v1/rpc/reverse_inventory_transaction');
      expect(jsonDecode(requests.single.body), {'p_transaction_id': idM2});
    });

    Future<ReversalFailure> failureFor(
      Future<http.Response> Function(http.Request request) handler,
    ) async {
      final repository = repositoryWith(handler);
      try {
        await repository.reverseTransaction(idM2);
      } on ReversalException catch (error) {
        return error.failure;
      }
      fail('reverseTransaction should have thrown');
    }

    test('a 200 answer that is not exactly one valid row is uncertain',
        () async {
      Map<String, Object?> r({
        Object? id = idM1,
        Object? qty = 5,
        Object? already = false,
      }) =>
          {
            'reversal_transaction_id': id,
            'current_quantity': qty,
            'already_reversed': already,
          };
      final answers = <String, Object>{
        'empty object': <String, Object>{},
        'empty list': <Object>[],
        'two rows': [r(), r()],
        'object instead of list': r(),
        'missing fields': [
          {'reversal_transaction_id': idM1}
        ],
        'id not a uuid': [r(id: 'not-a-uuid')],
        'id is a number': [r(id: 7)],
        'negative quantity': [r(qty: -1)],
        'quantity is a string': [r(qty: '5')],
        'quantity is a double': [r(qty: 5.5)],
        'already is a string': [r(already: 'false')],
      };
      for (final entry in answers.entries) {
        expect(
          await failureFor(
              (request) async => jsonResponse(request, entry.value)),
          ReversalFailure.uncertain,
          reason: entry.key,
        );
      }
    });

    test('maps the RPC errors to typed failures', () async {
      Future<http.Response> Function(http.Request) pg(String code, String msg,
              {int status = 400}) =>
          (request) async => jsonResponse(
                request,
                {'code': code, 'message': msg, 'details': null, 'hint': null},
                status: status,
              );
      expect(await failureFor(pg('P0001', 'authentication required')),
          ReversalFailure.signedOut);
      expect(await failureFor(pg('42501', 'permission denied', status: 401)),
          ReversalFailure.signedOut);
      expect(await failureFor(pg('P0001', 'transaction not found')),
          ReversalFailure.notFound);
      expect(await failureFor(pg('P0001', 'transaction cannot be reversed')),
          ReversalFailure.notReversible);
      expect(
          await failureFor(pg(
              'P0001', 'a newer addition of this part must be undone first')),
          ReversalFailure.newerAddition);
      expect(
          await failureFor(
              pg('P0001', 'insufficient inventory to reverse this addition')),
          ReversalFailure.insufficientStock);
      expect(await failureFor(pg('XX000', 'boom')), ReversalFailure.rejected);
      expect(
          await failureFor((request) async =>
              http.Response('<html>504</html>', 504, request: request)),
          ReversalFailure.uncertain);
      expect(
          await failureFor(
              (request) async => throw http.ClientException('reset')),
          ReversalFailure.uncertain);
    });
  });

  group('«Mi inventario» keeps zero-stock parts reachable', () {
    testWidgets('a row at 0 is listed, not counted, and opens its history',
        (tester) async {
      final repository = FakeInventoryRepository();
      repository.movements['3003'] = [
        movement(id: idM2, quantityChange: -2, minute: 2),
        movement(id: idM1, quantityChange: 2, minute: 1),
      ];
      await tester.pumpWidget(MaterialApp(
        home: InventoryPage(
          repository: repository,
          authUserSource: FakeAuthUserSource(userA),
          partImageBuilder: partImage,
        ),
      ));
      repository.pending.single.complete(const [
        InventoryItem(
            partNumber: '3001',
            quantity: 3,
            name: 'Brick 2 x 4',
            imagePath: null),
        InventoryItem(
            partNumber: '3003',
            quantity: 0,
            name: 'Brick 2 x 2',
            imagePath: null),
      ]);
      await tester.pumpAndSettle();

      expect(find.text('1 tipos de pieza · 3 unidades · 1 sin existencias'),
          findsOneWidget);
      expect(find.text('Sin existencias'), findsOneWidget);
      expect(find.text('×0'), findsNothing);

      await tester.tap(find.text('Pieza 3003'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Pieza 3003'), findsOneWidget);
      expect(find.text('Sin existencias'), findsOneWidget);
      expect(find.text('−2 · Manual'), findsOneWidget);
      expect(find.text('+2 · Manual'), findsOneWidget);

      // Closing the detail re-reads «Mi inventario».
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(repository.calls, [userA, userA]);
    });
  });

  group('Part detail', () {
    testWidgets('loading, then the server balance and ordered history',
        (tester) async {
      final repository = twoAdditions();
      final held = Completer<InventoryItem?>();
      repository.itemHandler = (part) => held.future;
      await pumpDetail(tester,
          repository: repository,
          auth: FakeAuthUserSource(userA),
          // The list said 99: the detail must show the server's value.
          item: const InventoryItem(
              partNumber: '3001',
              quantity: 99,
              name: 'Brick 2 x 4',
              imagePath: null),
          settle: false);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);

      held.complete(repository.balanceOf('3001'));
      await tester.pumpAndSettle();
      expect(find.text('Existencias: 8'), findsOneWidget);
      expect(find.text('Existencias: 99'), findsNothing);
      expect(find.text('Brick 2 x 4'), findsOneWidget);
      final first =
          tester.getTopLeft(find.byKey(const ValueKey('movement-$idM2'))).dy;
      final second =
          tester.getTopLeft(find.byKey(const ValueKey('movement-$idM1'))).dy;
      expect(first, lessThan(second), reason: 'newest first');
      expect(find.text('No hay más movimientos.'), findsOneWidget);
    });

    testWidgets('an empty history says so', (tester) async {
      final repository = FakeInventoryRepository();
      repository.balances['3001'] = brick8;
      await pumpDetail(tester,
          repository: repository, auth: FakeAuthUserSource(userA));
      expect(find.text('Sin movimientos registrados para esta pieza.'),
          findsOneWidget);
      expect(find.text('No hay incorporaciones que se puedan deshacer.'),
          findsOneWidget);
    });

    testWidgets('a failed load offers a retry', (tester) async {
      final repository = twoAdditions();
      var attempts = 0;
      repository.itemHandler = (part) async {
        if (++attempts == 1) throw Exception('offline');
        return repository.balanceOf(part);
      };
      await pumpDetail(tester,
          repository: repository, auth: FakeAuthUserSource(userA));
      expect(find.text('No se pudo cargar esta pieza.'), findsOneWidget);
      expect(find.textContaining('offline'), findsNothing);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Reintentar'));
      await tester.pumpAndSettle();
      expect(find.text('Existencias: 8'), findsOneWidget);
    });

    testWidgets('labels sources and reversal relations', (tester) async {
      final repository = FakeInventoryRepository();
      repository.balances['3001'] = brick8;
      final original =
          movement(id: idM1, quantityChange: 3, minute: 1, reversalId: 'r1');
      repository.movements['3001'] = [
        movement(
          id: 'r1',
          quantityChange: -3,
          source: 'reversal',
          minute: 5,
          reversalOf: idM1,
          originalQuantityChange: 3,
          originalCreatedAt: original.createdAt,
        ),
        movement(id: 's', quantityChange: 2, source: 'sorter', minute: 4),
        movement(id: 'sc', quantityChange: 1, source: 'scan', minute: 3),
        movement(id: 'sy', quantityChange: 1, source: 'system', minute: 2),
        original,
      ];
      await pumpDetail(tester,
          repository: repository, auth: FakeAuthUserSource(userA));

      expect(find.text('−3 · Reversión'), findsOneWidget);
      expect(find.textContaining('Deshace la incorporación +3 del'),
          findsOneWidget);
      expect(find.text('+2 · Clasificador'), findsOneWidget);
      expect(find.text('+1 · Escaneo'), findsOneWidget);
      expect(find.text('+1 · Sistema'), findsOneWidget);
      expect(find.text('+3 · Manual'), findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('movement-$idM1')),
              matching: find.textContaining('Deshecha')),
          findsOneWidget);
      // The latest unreversed addition is the sorter +2.
      expect(
          find.textContaining(
              'Última incorporación sin deshacer: +2 · Clasificador'),
          findsOneWidget);
      // Only its row is highlighted: not the reversal (negative), not the
      // reversed original, not older additions.
      expect(rowMarked(tester, 's'), isTrue);
      for (final id in ['r1', idM1, 'sc', 'sy']) {
        expect(rowMarked(tester, id), isFalse, reason: id);
      }
      expect(
          find.text('Puedes deshacer incorporaciones positivas. Las salidas '
              'de inventario se corrigen desde Ajustar cantidad.'),
          findsOneWidget);
      expect(undoButton(), findsOneWidget, reason: 'a single undo button');
    });

    testWidgets('a negative latest movement is never highlighted',
        (tester) async {
      final repository = FakeInventoryRepository();
      repository.balances['3001'] = brick8;
      repository.movements['3001'] = [
        movement(id: 'd', quantityChange: -2, minute: 3),
        movement(id: idM2, quantityChange: 3, minute: 2),
      ];
      await pumpDetail(tester,
          repository: repository, auth: FakeAuthUserSource(userA));
      expect(rowMarked(tester, 'd'), isFalse);
      expect(rowMarked(tester, idM2), isTrue);
    });

    testWidgets('history pages with «Cargar más»; refresh restarts it',
        (tester) async {
      final repository = FakeInventoryRepository()..pageSize = 2;
      repository.balances['3001'] = brick8;
      repository.movements['3001'] = [
        for (var i = 5; i >= 1; i--)
          movement(id: 'm$i', quantityChange: i, minute: i),
      ];
      await pumpDetail(tester,
          repository: repository, auth: FakeAuthUserSource(userA));

      Finder tile(String id) => find.byKey(ValueKey('movement-$id'));
      expect(tile('m5'), findsOneWidget);
      expect(tile('m4'), findsOneWidget);
      expect(tile('m3'), findsNothing);
      expect(find.text('No hay más movimientos.'), findsNothing,
          reason: 'a first page is not the whole history');

      await tester.tap(find.text('Cargar más'));
      await tester.pumpAndSettle();
      expect(tile('m3'), findsOneWidget);
      expect(tile('m2'), findsOneWidget);
      await tester.tap(find.text('Cargar más'));
      await tester.pumpAndSettle();
      expect(tile('m1'), findsOneWidget);
      expect(find.text('Cargar más'), findsNothing);
      expect(find.text('No hay más movimientos.'), findsOneWidget);
      expect(repository.historyCalls.map((c) => c.$2?.id), [null, 'm4', 'm2']);

      await tester.tap(find.byTooltip('Actualizar'));
      await tester.pumpAndSettle();
      expect(repository.historyCalls.last.$2, isNull);
      expect(tile('m3'), findsNothing);
    });

    testWidgets('a failed «Cargar más» keeps the page and can retry',
        (tester) async {
      final repository = FakeInventoryRepository()..pageSize = 1;
      repository.balances['3001'] = brick8;
      repository.movements['3001'] = [
        movement(id: 'm2', quantityChange: 2, minute: 2),
        movement(id: 'm1', quantityChange: 1, minute: 1),
      ];
      await pumpDetail(tester,
          repository: repository, auth: FakeAuthUserSource(userA));
      repository.historyHandler = (part, after) async => after == null
          ? repository.serverPage(part, after)
          : throw Exception('x');

      await tester.tap(find.text('Cargar más'));
      await tester.pumpAndSettle();
      expect(
          find.text('No se pudieron cargar más movimientos.'), findsOneWidget);
      expect(find.byKey(const ValueKey('movement-m2')), findsOneWidget);

      repository.historyHandler = null;
      await tester.tap(find.text('Cargar más'));
      await tester.pumpAndSettle();
      expect(find.byKey(const ValueKey('movement-m1')), findsOneWidget);
    });

    testWidgets('the eligible addition does not depend on the loaded page',
        (tester) async {
      final repository = FakeInventoryRepository()..pageSize = 1;
      repository.balances['3001'] = brick8;
      // The visible first page holds only a decrement; the eligible
      // addition is further down and comes from the server-side query.
      repository.movements['3001'] = [
        movement(id: 'd', quantityChange: -1, minute: 3),
        movement(id: idM2, quantityChange: 3, minute: 2),
        movement(id: idM1, quantityChange: 6, minute: 1),
      ];
      await pumpDetail(tester,
          repository: repository, auth: FakeAuthUserSource(userA));

      expect(find.byKey(const ValueKey('movement-$idM2')), findsNothing);
      expect(repository.latestCalls, ['3001']);
      // The card still identifies the candidate (amount, origin, date).
      expect(
          find.textContaining(
              'Última incorporación sin deshacer: +3 · Manual · '
              '${formatMovementDate(DateTime.utc(2026, 10, 15, 10, 2))}'),
          findsOneWidget);
      expect(tester.widget<TextButton>(undoButton()).onPressed, isNotNull);
      // The loaded row (a decrement) is not highlighted in its place.
      expect(rowMarked(tester, 'd'), isFalse);

      await tester.tap(find.text('Cargar más'));
      await tester.pumpAndSettle();
      expect(rowMarked(tester, idM2), isTrue,
          reason: 'highlighted once its row is loaded');
    });

    testWidgets('«Ajustar cantidad» reuses M2.3 and re-reads on return',
        (tester) async {
      final repository = twoAdditions();
      await pumpDetail(tester,
          repository: repository, auth: FakeAuthUserSource(userA));
      await tester.tap(find.widgetWithText(OutlinedButton, 'Ajustar cantidad'));
      await tester.pumpAndSettle();
      expect(find.text('Ajustar inventario'), findsOneWidget);
      expect(find.text('Pieza 3001 · Tienes 8'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(repository.itemCalls, ['3001', '3001']);
      expect(repository.historyCalls, hasLength(2));
    });
  });

  group('Session-bound actions and reported balances', () {
    Future<void> openUndoDialog(WidgetTester tester) async {
      await tester.tap(undoButton());
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AlertDialog, 'Deshacer incorporación'),
          findsOneWidget);
    }

    testWidgets('dialog open, A → B, then «Deshacer»: nothing is sent',
        (tester) async {
      final repository = twoAdditions();
      final auth = FakeAuthUserSource(userA);
      await pumpDetail(tester, repository: repository, auth: auth);
      final reads = repository.itemCalls.length;

      await openUndoDialog(tester);
      auth.emit(userB);
      await tester.pump();
      await tester.tap(find.widgetWithText(ElevatedButton, 'Deshacer'));
      await tester.pumpAndSettle();

      expect(repository.reverseCalls, isEmpty);
      expect(find.textContaining('La sesión cambió'), findsOneWidget);
      expect(repository.itemCalls, hasLength(reads));
    });

    testWidgets(
        'dialog open, A → sign-out → A, then «Deshacer»: nothing is '
        'sent', (tester) async {
      final repository = twoAdditions();
      final auth = FakeAuthUserSource(userA);
      await pumpDetail(tester, repository: repository, auth: auth);
      final reads = repository.itemCalls.length;

      await openUndoDialog(tester);
      auth.emit(null);
      await tester.pump();
      auth.emit(userA); // the same account, but a new session
      await tester.pump();
      await tester.tap(find.widgetWithText(ElevatedButton, 'Deshacer'));
      await tester.pumpAndSettle();

      expect(repository.reverseCalls, isEmpty);
      expect(find.textContaining('La sesión cambió'), findsOneWidget);
      expect(repository.itemCalls, hasLength(reads),
          reason: 'a discarded screen is not reactivated by a reload');
    });

    testWidgets('dialog open in the same session: «Deshacer» works',
        (tester) async {
      final repository = twoAdditions();
      final auth = FakeAuthUserSource(userA);
      await pumpDetail(tester, repository: repository, auth: auth);
      auth.emit(userA); // a token refresh: same user, same session
      await tester.pump();

      await openUndoDialog(tester);
      await tester.tap(find.widgetWithText(ElevatedButton, 'Deshacer'));
      await tester.pumpAndSettle();
      expect(repository.reverseCalls, [idM2]);
    });

    for (final (label, switchSession) in [
      ('A → B', (FakeAuthUserSource auth) => auth.emit(userB)),
      (
        'A → sign-out → A',
        (FakeAuthUserSource auth) {
          auth.emit(null);
          auth.emit(userA);
        }
      ),
    ]) {
      testWidgets(
          'returning from «Ajustar cantidad» after $label does not '
          'reload or reactivate the detail', (tester) async {
        final repository = twoAdditions();
        final auth = FakeAuthUserSource(userA);
        await pumpDetail(tester, repository: repository, auth: auth);
        final reads = repository.itemCalls.length;
        final pages = repository.historyCalls.length;

        await tester
            .tap(find.widgetWithText(OutlinedButton, 'Ajustar cantidad'));
        await tester.pumpAndSettle();
        switchSession(auth);
        await tester.pumpAndSettle();
        await tester.pageBack();
        await tester.pumpAndSettle();

        expect(find.widgetWithText(AppBar, 'Pieza 3001'), findsOneWidget);
        expect(find.textContaining('La sesión cambió'), findsOneWidget);
        expect(repository.itemCalls, hasLength(reads));
        expect(repository.historyCalls, hasLength(pages));
        expect(find.text('Existencias: 8'), findsNothing);
      });
    }

    testWidgets(
        'undo to 5, then adjust to 7: nothing claims the balance is '
        'still 5', (tester) async {
      final repository = twoAdditions();
      await pumpDetail(tester,
          repository: repository, auth: FakeAuthUserSource(userA));
      await confirmUndo(tester);
      await tester.pumpAndSettle();
      expect(find.text('Existencias: 5'), findsOneWidget);

      // Adjust +2 through the M2.3 screen; the server ends at 7.
      await tester.tap(find.widgetWithText(OutlinedButton, 'Ajustar cantidad'));
      await tester.pumpAndSettle();
      await tester.enterText(find.widgetWithText(TextField, 'Cantidad'), '2');
      await tester.pump();
      await tester.tap(find.text('Revisar cambio'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ElevatedButton, 'Confirmar'));
      await tester.pump();
      repository.balances['3001'] = const InventoryItem(
        partNumber: '3001',
        quantity: 7,
        name: 'Brick 2 x 4',
        imagePath: null,
      );
      repository.pendingAdjustments.single.complete(7);
      await tester.pumpAndSettle();

      expect(find.widgetWithText(AppBar, 'Pieza 3001'), findsOneWidget);
      expect(find.text('Existencias: 7'), findsOneWidget);
      expect(find.text('Existencias: 5'), findsNothing);
      expect(find.textContaining('Ahora tienes 5'), findsNothing);
      expect(find.textContaining('tienes 5'), findsNothing);
      expect(
          find.textContaining('Saldo informado al deshacer: 5'), findsNothing,
          reason: 'the stale undo notice is cleared after the adjustment');
      expect(repository.reverseCalls, [idM2]);
    });

    testWidgets(
        'while undoing, pull-to-refresh and «Cargar más» start no '
        'reads; the re-read after the RPC still runs', (tester) async {
      final repository = twoAdditions()..pageSize = 1;
      final pending = Completer<ReversalResult>();
      repository.reverseHandler = (id) => pending.future;
      await pumpDetail(tester,
          repository: repository, auth: FakeAuthUserSource(userA));
      final pages = repository.historyCalls.length;

      await confirmUndo(tester);
      expect(
          tester
              .widget<TextButton>(find.widgetWithText(TextButton, 'Cargar más'))
              .onPressed,
          isNull);
      await tester.tap(find.text('Cargar más'), warnIfMissed: false);
      await tester.fling(find.text('Historial'), const Offset(0, 400), 1000);
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      expect(repository.historyCalls, hasLength(pages));
      expect(repository.itemCalls, hasLength(1));

      pending.complete(repository.serverReverse(idM2));
      await tester.pumpAndSettle();
      expect(repository.historyCalls, hasLength(pages + 1));
      expect(repository.itemCalls, hasLength(2));
    });
  });

  group('Undo the latest addition', () {
    testWidgets('cancelling the confirmation sends nothing', (tester) async {
      final repository = twoAdditions();
      await pumpDetail(tester,
          repository: repository, auth: FakeAuthUserSource(userA));

      await tester.tap(undoButton());
      await tester.pumpAndSettle();
      expect(find.text('Pieza 3001 · Brick 2 x 4'), findsOneWidget);
      expect(find.textContaining('Se descontarán 3 unidades'), findsOneWidget);
      expect(find.textContaining('quedarán en el historial'), findsOneWidget);
      await tester.tap(find.widgetWithText(TextButton, 'Cancelar'));
      await tester.pumpAndSettle();
      expect(repository.reverseCalls, isEmpty);
    });

    testWidgets('undoes it, keeps both movements and re-reads', (tester) async {
      final repository = twoAdditions();
      await pumpDetail(tester,
          repository: repository, auth: FakeAuthUserSource(userA));

      await confirmUndo(tester);
      await tester.pumpAndSettle();

      expect(repository.reverseCalls, [idM2]);
      expect(find.textContaining('Se descontaron 3 unidades'), findsOneWidget);
      expect(find.textContaining('Saldo informado al deshacer: 5'),
          findsOneWidget);
      expect(find.textContaining('Ahora tienes'), findsNothing);
      expect(find.text('Existencias: 5'), findsOneWidget);
      expect(repository.itemCalls, hasLength(2), reason: 're-read');
      expect(find.text('−3 · Reversión'), findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('movement-$idM2')),
              matching: find.textContaining('Deshecha')),
          findsOneWidget);
      // The previous addition becomes the eligible one, and the highlight
      // moves with it.
      expect(find.textContaining('Última incorporación sin deshacer: +5'),
          findsOneWidget);
      expect(rowMarked(tester, idM1), isTrue);
      expect(rowMarked(tester, idM2), isFalse);
      expect(rowMarked(tester, 'aaaaaaaa-0000-4000-8000-000000000001'), isFalse,
          reason: 'the reversal row itself is never a candidate');
    });

    testWidgets('already reversed is reported without another discount',
        (tester) async {
      final repository = twoAdditions();
      repository.reverseHandler = (id) async => const ReversalResult(
            reversalTransactionId: idM1,
            currentQuantity: 8,
            alreadyReversed: true,
          );
      await pumpDetail(tester,
          repository: repository, auth: FakeAuthUserSource(userA));
      await confirmUndo(tester);
      await tester.pumpAndSettle();

      expect(find.textContaining('Saldo informado en ese momento: 8'),
          findsOneWidget);
      expect(find.textContaining('ya estaba deshecha; no se descontó nada'),
          findsOneWidget);
      expect(find.textContaining('Se descontaron'), findsNothing);
      expect(find.text('Existencias: 8'), findsOneWidget);
    });

    testWidgets('insufficient balance: hint, then the server refuses',
        (tester) async {
      final repository = twoAdditions(balance: 2);
      await pumpDetail(tester,
          repository: repository, auth: FakeAuthUserSource(userA));
      expect(find.textContaining('puede que no alcance'), findsOneWidget);

      await confirmUndo(tester);
      await tester.pumpAndSettle();
      expect(repository.reverseCalls, [idM2]);
      expect(find.textContaining('No tienes suficientes unidades'),
          findsOneWidget);
      expect(find.text('Existencias: 2'), findsOneWidget);
      expect(find.text('Comprobar estado'), findsNothing);
    });

    testWidgets('the latest addition changed meanwhile: refused and re-read',
        (tester) async {
      final repository = twoAdditions();
      await pumpDetail(tester,
          repository: repository, auth: FakeAuthUserSource(userA));
      // Another device adds +4 before the undo reaches the server.
      repository.movements['3001']!
          .insert(0, movement(id: 'm-new', quantityChange: 4, minute: 9));

      await confirmUndo(tester);
      await tester.pumpAndSettle();
      expect(repository.reverseCalls, [idM2]);
      expect(find.textContaining('Hay una incorporación más reciente'),
          findsOneWidget);
      expect(find.textContaining('Última incorporación sin deshacer: +4'),
          findsOneWidget);
    });

    testWidgets('one undo at a time; adjusting and leaving wait',
        (tester) async {
      final repository = twoAdditions();
      final pending = Completer<ReversalResult>();
      repository.reverseHandler = (id) => pending.future;
      await pumpDetail(tester,
          repository: repository, auth: FakeAuthUserSource(userA));
      final route = ModalRoute.of(tester.element(find.byType(PartDetailPage)))!;

      await confirmUndo(tester);
      expect(repository.reverseCalls, hasLength(1));
      expect(find.text('Deshaciendo la incorporación…'), findsOneWidget);
      expect(undoButton(), findsNothing);
      expect(
          tester
              .widget<OutlinedButton>(
                  find.widgetWithText(OutlinedButton, 'Ajustar cantidad'))
              .onPressed,
          isNull);
      expect(
          tester
              .widget<IconButton>(
                  find.widgetWithIcon(IconButton, Icons.refresh))
              .onPressed,
          isNull);

      await tester.pageBack();
      await tester.pump();
      expect(route.isCurrent, isTrue);
      expect(find.text('Espera a que termine la operación.'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(route.isCurrent, isTrue);

      pending.complete(repository.serverReverse(idM2));
      await tester.pumpAndSettle();
      expect(repository.reverseCalls, hasLength(1));
      expect(find.textContaining('Se descontaron 3 unidades'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('base'), findsOneWidget);
    });

    test('a second reverse while one is in flight does nothing', () async {
      final repository = twoAdditions();
      final pending = Completer<ReversalResult>();
      repository.reverseHandler = (id) => pending.future;
      final controller = PartDetailController(
        repository: repository,
        authUserSource: FakeAuthUserSource(userA),
        item: brick8,
      )..start();
      addTearDown(controller.dispose);
      await pumpEventQueue();
      final target = ReversalTarget.of(controller.latestAddition!);

      final generation = controller.sessionGeneration;
      final first = controller.reverse(target, sessionGeneration: generation);
      final second = controller.reverse(target, sessionGeneration: generation);
      expect(controller.isBusy, isTrue);
      pending.complete(repository.serverReverse(idM2));
      await Future.wait([first, second]);
      expect(repository.reverseCalls, [idM2]);
      expect(controller.isBusy, isFalse);
    });

    testWidgets(
        'uncertain: no auto retry; the manual retry keeps the same id '
        'even after the latest changed', (tester) async {
      final repository = twoAdditions();
      var attempts = 0;
      repository.reverseHandler = (id) async {
        if (++attempts == 1) {
          throw const ReversalException(ReversalFailure.uncertain);
        }
        return repository.serverReverse(id);
      };
      await pumpDetail(tester,
          repository: repository, auth: FakeAuthUserSource(userA));
      await confirmUndo(tester);
      await tester.pumpAndSettle();

      expect(find.textContaining('es posible que ya se haya aplicado'),
          findsOneWidget);
      expect(undoButton(), findsNothing,
          reason: 'no other target is offered while this one is unsettled');
      // The card keeps describing the pending target.
      expect(
          find.textContaining('Deshacer pendiente de confirmar: +3 · Manual'),
          findsOneWidget);
      expect(
          find.descendant(
              of: find.byKey(const ValueKey('movement-$idM2')),
              matching: find.textContaining('Deshacer pendiente de confirmar')),
          findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      expect(repository.reverseCalls, [idM2]);

      // A newer addition appears and a check shows m2 still unreversed.
      repository.movements['3001']!
          .insert(0, movement(id: 'm-new', quantityChange: 4, minute: 9));
      await tester.tap(find.text('Comprobar estado'));
      await tester.pumpAndSettle();
      expect(find.textContaining('es posible que ya se haya aplicado'),
          findsOneWidget);
      expect(repository.reversalLookups, [idM2]);
      // m-new is now the server's candidate, but it is not suggested while
      // m2's undo is unsettled.
      expect(rowMarked(tester, 'm-new'), isFalse);
      expect(undoButton(), findsNothing);
      expect(find.textContaining('Deshacer pendiente de confirmar: +3'),
          findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, 'Reintentar'));
      await tester.pumpAndSettle();
      expect(find.text('Se reintentará exactamente la misma incorporación.'),
          findsOneWidget);
      expect(find.textContaining('Se descontarán 3 unidades'), findsOneWidget);
      await tester.tap(find.widgetWithText(ElevatedButton, 'Deshacer'));
      await tester.pumpAndSettle();

      expect(repository.reverseCalls, [idM2, idM2],
          reason: 'never silently retargeted to m-new');
      expect(find.textContaining('Hay una incorporación más reciente'),
          findsOneWidget);
    });

    testWidgets('a read that finds the target reversed settles it',
        (tester) async {
      final repository = twoAdditions();
      repository.reverseHandler = (id) async {
        repository.serverReverse(id); // applied...
        throw const ReversalException(ReversalFailure.uncertain); // ...lost
      };
      await pumpDetail(tester,
          repository: repository, auth: FakeAuthUserSource(userA));
      await confirmUndo(tester);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Comprobar estado'));
      await tester.pumpAndSettle();
      expect(find.text('La incorporación ya está deshecha.'), findsOneWidget);
      expect(find.textContaining('es posible que ya se haya aplicado'),
          findsNothing);
      expect(find.text('Comprobar estado'), findsNothing);
      expect(find.widgetWithText(TextButton, 'Reintentar'), findsNothing);
      expect(find.textContaining('Se descontaron'), findsNothing,
          reason: 'no amounts are invented');
      expect(find.text('Existencias: 5'), findsOneWidget);
      expect(repository.reverseCalls, [idM2]);
    });

    testWidgets('success followed by a failed re-read keeps the result',
        (tester) async {
      final repository = twoAdditions();
      await pumpDetail(tester,
          repository: repository, auth: FakeAuthUserSource(userA));
      repository.itemHandler = (part) async => throw Exception('offline');

      await confirmUndo(tester);
      await tester.pumpAndSettle();
      expect(find.textContaining('Se descontaron 3 unidades'), findsOneWidget);
      expect(find.text('Existencias: 5'), findsOneWidget,
          reason: 'the balance the server reported');
      expect(find.textContaining('No se pudo actualizar'), findsOneWidget);
      expect(find.textContaining('No se pudo deshacer'), findsNothing);

      repository.itemHandler = null;
      await tester.tap(find.byTooltip('Actualizar'));
      await tester.pumpAndSettle();
      expect(find.textContaining('No se pudo actualizar'), findsNothing);
      expect(find.text('−3 · Reversión'), findsOneWidget);
      expect(repository.reverseCalls, [idM2]);
    });

    testWidgets('a session change drops the data and the late answer',
        (tester) async {
      final repository = twoAdditions();
      final pending = Completer<ReversalResult>();
      repository.reverseHandler = (id) => pending.future;
      final auth = FakeAuthUserSource(userA);
      await pumpDetail(tester, repository: repository, auth: auth);
      final reads = repository.itemCalls.length;

      await confirmUndo(tester);
      auth.emit(userB);
      await tester.pump();
      expect(find.textContaining('La sesión cambió'), findsOneWidget);
      expect(find.text('Existencias: 8'), findsNothing);

      pending.complete(repository.serverReverse(idM2));
      await tester.pumpAndSettle();
      expect(find.textContaining('Se descontaron'), findsNothing);
      expect(find.textContaining('La sesión cambió'), findsOneWidget);
      expect(repository.itemCalls, hasLength(reads), reason: 'no re-read');
    });

    test('a late answer leaves nothing for the new session', () async {
      final repository = twoAdditions();
      final pending = Completer<ReversalResult>();
      repository.reverseHandler = (id) => pending.future;
      final auth = FakeAuthUserSource(userA);
      final controller = PartDetailController(
        repository: repository,
        authUserSource: auth,
        item: brick8,
      )..start();
      addTearDown(controller.dispose);
      await pumpEventQueue();

      final reversing = controller.reverse(
        ReversalTarget.of(controller.latestAddition!),
        sessionGeneration: controller.sessionGeneration,
      );
      auth.emit(userB);
      await pumpEventQueue();
      pending.complete(repository.serverReverse(idM2));
      await reversing;

      expect(controller.status, PartDetailStatus.discarded);
      expect(controller.reversal, isNull);
      expect(controller.quantity, isNull);
      expect(controller.movements, isEmpty);
      expect(controller.isBusy, isFalse);
    });
  });

  testWidgets('over HTTP, the only write is reverse_inventory_transaction',
      (tester) async {
    final requests = <http.Request>[];
    var reversed = false;
    final client =
        (await tester.runAsync(() async => fakeClient((request) async {
              requests.add(request);
              final q = request.url.queryParameters;
              switch ('${request.method} ${request.url.path}') {
                case 'GET /rest/v1/user_inventory':
                  return jsonResponse(request, [
                    {
                      'part_number': '3001',
                      'quantity': reversed ? 5 : 8,
                      'parts': {'name': 'Brick 2 x 4', 'image_path': null},
                    }
                  ]);
                case 'GET /rest/v1/inventory_transactions':
                  final m2 = row(idM2, 3,
                      createdAt: '2026-10-15T10:02:00+00:00',
                      reversals: reversed
                          ? [
                              {'id': idM1}
                            ]
                          : []);
                  final m1 =
                      row('m1-old', 5, createdAt: '2026-10-15T10:01:00+00:00');
                  if (q.containsKey('reversals')) {
                    return jsonResponse(request, [reversed ? m1 : m2]);
                  }
                  return jsonResponse(request, [
                    if (reversed)
                      row(idM1, -3,
                          source: 'reversal',
                          createdAt: '2026-10-15T10:03:00+00:00',
                          reversalOf: idM2,
                          original: {
                            'id': idM2,
                            'quantity_change': 3,
                            'created_at': '2026-10-15T10:02:00+00:00',
                          }),
                    m2,
                    m1,
                  ]);
                case 'POST /rest/v1/rpc/reverse_inventory_transaction':
                  reversed = true;
                  return jsonResponse(request, [
                    {
                      'reversal_transaction_id': idM1,
                      'current_quantity': 5,
                      'already_reversed': false,
                    }
                  ]);
              }
              return jsonResponse(request, {'message': 'unexpected'},
                  status: 404);
            })))!;

    try {
      tester.view.physicalSize = const Size(900, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      await tester.pumpWidget(MaterialApp(
        home: InventoryPage(
          repository: InventoryRepository(client: client),
          authUserSource: FakeAuthUserSource(userA),
          partImageBuilder: partImage,
        ),
      ));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Pieza 3001'));
      await tester.pumpAndSettle();
      await confirmUndo(tester);
      await tester.pumpAndSettle();
      expect(find.textContaining('Se descontaron 3 unidades'), findsOneWidget);
      expect(find.text('−3 · Reversión'), findsOneWidget);

      final writes = requests.where((r) => r.method != 'GET').toList();
      expect(writes.map((r) => '${r.method} ${r.url.path}'),
          ['POST /rest/v1/rpc/reverse_inventory_transaction']);
      expect(jsonDecode(writes.single.body), {'p_transaction_id': idM2});
      for (final request in requests) {
        expect(request.url.path, isNot(contains('adjust_inventory')));
        expect(request.url.path, isNot(contains('confirm_scan')));
      }
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(client.dispose);
    }
  });
}
