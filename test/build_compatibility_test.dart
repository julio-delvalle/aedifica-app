// Offline, deterministic tests for «Construcciones con mi inventario» (M3.3),
// its part lists (M3.2), the ranking (M3.4) and the «Descubrir» entry. The
// catalog, the inventory, the auth session and every image are fakes;
// nothing initializes Supabase or touches the network.

import 'dart:async';
import 'dart:math' as math;
import 'dart:typed_data';

import 'package:cached_network_image/cached_network_image.dart';

import 'package:camera_test_app/data/catalog_repository.dart';
import 'package:camera_test_app/data/build_completeness.dart';
import 'package:camera_test_app/data/inventory_repository.dart';
import 'package:camera_test_app/ui/inventory/build_compatibility_controller.dart';
import 'package:camera_test_app/ui/inventory/build_compatibility_page.dart';
import 'package:camera_test_app/ui/bottom_navbar.dart';
import 'package:camera_test_app/ui/inventory/inventory_page.dart';
import 'package:camera_test_app/ui/search/search_main_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'support/inventory_fakes.dart';

const userA = 'u1';
const userB = 'u2';

/// Every listBuilds call gets its own completer.
class FakeCatalogRepository implements CatalogRepository {
  final List<Completer<List<CatalogBuild>>> pending = [];

  @override
  Future<List<CatalogBuild>> listBuilds() {
    final completer = Completer<List<CatalogBuild>>();
    pending.add(completer);
    return completer.future;
  }

  @override
  Future<CatalogBuild?> getBuildById(String id) =>
      throw UnimplementedError('not used by this screen');
}

CatalogPartRequirement part(
  String partNumber,
  int quantity, {
  String? name,
  String? imagePath,
}) =>
    CatalogPartRequirement(
      partNumber: partNumber,
      name: name ?? 'Pieza nombrada $partNumber',
      imagePath: imagePath,
      quantityRequired: quantity,
    );

CatalogBuild build(
  String id,
  String name,
  List<CatalogPartRequirement> requirements, {
  int? legacyId,
  String? cover,
}) =>
    CatalogBuild(
      id: id,
      legacyId: legacyId,
      name: name,
      description: '',
      coverImagePath: cover,
      manualPath: null,
      sourceUrl: null,
      totalPieces: requirements.fold(0, (s, r) => s + r.quantityRequired),
      hasBom: requirements.isNotEmpty,
      requirements: requirements,
    );

InventoryItem held(String partNumber, int quantity) => InventoryItem(
      partNumber: partNumber,
      quantity: quantity,
      name: null,
      imagePath: null,
    );

final torre = build('b-torre', 'Torre', [part('3001', 2), part('3003', 4)]);
final puente = build('b-puente', 'Puente', [
  part('3001', 3, name: 'Brick 2 x 4', imagePath: 'parts/3001.png'),
  part('3004', 1, name: ''),
  part('3001', 4, name: 'Brick 2 x 4', imagePath: 'parts/3001.png'),
]);
final muro = build('b-muro', 'Muro', [part('3010', 5)]);
final legacy6 = build('b-legacy6', 'Legacy seis', const [], legacyId: 6);
final casi = build('b-casi', 'Casi completa', [part('3020', 1000)]);
final catalog = [torre, puente, muro, legacy6, casi];

/// Torre exact, Puente 5/8, Muro 0/5, Casi 999/1000.
final balances = [
  held('3001', 5),
  held('3003', 4),
  held('3020', 999),
  held('9999', 50),
];

final imagePaths = <String?>[];
final coverPaths = <String?>[];

Widget partImage(BuildContext context, String? path) {
  imagePaths.add(path);
  return const Icon(Icons.extension);
}

Widget coverImage(BuildContext context, String? path) {
  coverPaths.add(path);
  return Icon(Icons.image, key: ValueKey('cover-$path'));
}

Future<void> pumpPage(
  WidgetTester tester, {
  required FakeCatalogRepository catalogRepository,
  required FakeInventoryRepository inventory,
  required FakeAuthUserSource auth,
  Size size = const Size(900, 3200),
}) async {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
  imagePaths.clear();
  coverPaths.clear();
  await tester.pumpWidget(MaterialApp(
    home: BuildCompatibilityPage(
      catalogRepository: catalogRepository,
      inventoryRepository: inventory,
      authUserSource: auth,
      partImageBuilder: partImage,
      coverImageBuilder: coverImage,
    ),
  ));
}

/// A build whose single part A is [covered] of [required] units held.
CatalogBuild ratio(String id, int covered, int required) =>
    build(id, 'Ratio $id', [part('A$id', required)]);

Map<String, int> ratioStock(Map<String, (int, int)> builds) =>
    {for (final e in builds.entries) 'A${e.key}': e.value.$1};

Finder partRow(String buildId, String partNumber) =>
    find.byKey(ValueKey('part-$buildId-$partNumber'));

Finder inRow(Finder row, Finder matching) =>
    find.descendant(of: row, matching: matching);

Future<void> answer(
  WidgetTester tester,
  FakeCatalogRepository catalogRepository,
  FakeInventoryRepository inventory, {
  List<CatalogBuild>? builds,
  List<InventoryItem>? items,
}) async {
  catalogRepository.pending.last.complete(builds ?? catalog);
  inventory.pending.last.complete(items ?? balances);
  await tester.pumpAndSettle();
}

/// The fake auth stream delivers its event in a microtask, after the frame
/// of a first pump; the second pump renders what the controller (already
/// cleared on the event itself) now holds.
Future<void> deliver(WidgetTester tester) async {
  await tester.pump();
  await tester.pump();
}

Finder subtitleOf(String buildId) => find.descendant(
      of: find.byKey(ValueKey('build-$buildId')),
      matching: find.byType(Text),
    );

String tileText(WidgetTester tester, String buildId) =>
    tester.widgetList<Text>(subtitleOf(buildId)).map((t) => t.data).join(' | ');

BuildCompleteness completeness(int required, int available) =>
    evaluateBuildCompleteness(
      requirements: [BuildRequirement(partNumber: 'A', quantity: required)],
      availableByPart: {'A': available},
    );

void main() {
  group('formatCompleteness', () {
    test('never shows 100% for an incomplete build', () {
      expect(formatCompleteness(completeness(1000, 999)), '99%');
      expect(formatCompleteness(completeness(10000, 9999)), '99%');
      expect(formatCompleteness(completeness(3, 2)), '66%');
      expect(formatCompleteness(completeness(2, 2)), '100%');
    });

    test('never shows 0% for a partially covered build', () {
      expect(formatCompleteness(completeness(1000, 1)), '<1%');
      expect(formatCompleteness(completeness(1000, 0)), '0%');
    });

    test('has no percentage without a BOM', () {
      final empty = evaluateBuildCompleteness(
        requirements: const [],
        availableByPart: const {'A': 1},
      );
      expect(formatCompleteness(empty), isNull);
    });
  });

  group('BuildEvaluation', () {
    test('classifies only from the engine fields, keeping catalog order', () {
      final available = {for (final i in balances) i.partNumber: i.quantity};
      final evaluations = [
        for (final b in catalog) BuildEvaluation.of(b, available),
      ];

      expect(evaluations.map((e) => e.category), [
        BuildCategory.buildable,
        BuildCategory.partial,
        BuildCategory.noCoverage,
        BuildCategory.noBom,
        BuildCategory.partial,
      ]);
      expect(evaluations[3].result!.completeness, isNull);
      expect(evaluations[3].result!.isBuildable, isFalse);
    });

    test('an invalid requirement is not evaluable instead of a percentage', () {
      final broken = build('b-x', 'Rota', [part('3001', 0)]);
      final evaluation = BuildEvaluation.of(broken, const {'3001': 5});

      expect(evaluation.category, BuildCategory.notEvaluable);
      expect(evaluation.result, isNull);
      expect(evaluation.parts, isEmpty);
    });

    test('groups duplicate rows: summed requirement, engine shortfall', () {
      final available = {for (final i in balances) i.partNumber: i.quantity};
      final lines = BuildEvaluation.of(puente, available).parts;

      expect(lines.map((l) => l.partNumber), ['3001', '3004']);
      expect(lines[0].required, 7, reason: '3 + 4, not the first row');
      expect(lines[0].missing, 2);
      expect(lines[0].covered, 5);
      expect(lines[0].name, 'Brick 2 x 4');
      expect(lines[0].imagePath, 'parts/3001.png');
      expect(lines[1].name, isNull);
      expect(lines[1].covered, 0);
      expect(BuildEvaluation.of(legacy6, available).parts, isEmpty);
    });
  });

  group('rankEvaluations', () {
    List<String> idsOf(List<BuildEvaluation> evaluations) =>
        [for (final e in evaluations) e.build.id];

    Map<BuildCategory, List<BuildEvaluation>> rank(
      List<CatalogBuild> builds,
      Map<String, int> stock,
    ) =>
        rankEvaluations([for (final b in builds) BuildEvaluation.of(b, stock)]);

    test('partials by exact completeness, even when both read 62%', () {
      final builds = [ratio('1', 621, 1000), ratio('2', 629, 1000)];
      final stock = ratioStock({'1': (621, 1000), '2': (629, 1000)});
      final ranked = rank(builds, stock)[BuildCategory.partial]!;

      expect(idsOf(ranked), ['2', '1']);
      expect(ranked.map((e) => formatCompleteness(e.result!)), ['62%', '62%']);
    });

    test('ties keep catalog order, whatever the denominators', () {
      final builds = [
        ratio('x', 2, 4),
        ratio('hi', 3, 4),
        ratio('y', 1, 2),
        ratio('z', 50, 100),
      ];
      final stock = ratioStock({
        'x': (2, 4),
        'hi': (3, 4),
        'y': (1, 2),
        'z': (50, 100),
      });
      expect(idsOf(rank(builds, stock)[BuildCategory.partial]!),
          ['hi', 'x', 'y', 'z']);
    });

    test('compares huge unit counts without overflow', () {
      // 1 of 2^62 against 2 of 4: the cross product 2 · 2^62 = 2^63 does not
      // fit in a 64-bit int, so plain int arithmetic would rank them wrong.
      const huge = 1 << 62;
      final builds = [ratio('lo', 1, huge), ratio('hi', 2, 4)];
      final stock = ratioStock({'lo': (1, huge), 'hi': (2, 4)});
      expect(idsOf(rank(builds, stock)[BuildCategory.partial]!), ['hi', 'lo']);
    });

    test('a long run of ties still keeps catalog order', () {
      // Past 32 elements List.sort stops being an insertion sort.
      final ids = [for (var i = 0; i < 40; i++) 't$i'];
      final builds = [
        for (final (i, id) in ids.indexed) ratio(id, i + 1, 2 * (i + 1)),
      ];
      final stock = ratioStock({
        for (final (i, id) in ids.indexed) id: (i + 1, 2 * (i + 1)),
      });
      expect(idsOf(rank(builds, stock)[BuildCategory.partial]!), ids);
    });

    test('other categories keep catalog order; no BOM is not ranked', () {
      final ranked = rank([
        build('n1', 'Sin BOM 1', const []),
        ratio('p', 1, 4),
        build('ok2', 'Lista 2', [part('Q', 1)]),
        build('n2', 'Sin BOM 2', const []),
        build('ok1', 'Lista 1', [part('Q', 1)]),
        build('bad', 'Rota', [part('Q', 0)]),
      ], {
        'Q': 1,
        ...ratioStock({'p': (1, 4)}),
      });

      expect(idsOf(ranked[BuildCategory.buildable]!), ['ok2', 'ok1']);
      expect(idsOf(ranked[BuildCategory.partial]!), ['p']);
      expect(idsOf(ranked[BuildCategory.noBom]!), ['n1', 'n2']);
      expect(idsOf(ranked[BuildCategory.notEvaluable]!), ['bad']);
    });

    test('does not reorder its input', () {
      final evaluations = List<BuildEvaluation>.unmodifiable([
        for (final b in [ratio('1', 1, 4), ratio('2', 3, 4)])
          BuildEvaluation.of(b, ratioStock({'1': (1, 4), '2': (3, 4)})),
      ]);
      final ranked = rankEvaluations(evaluations);

      expect(idsOf(ranked[BuildCategory.partial]!), ['2', '1']);
      expect(idsOf(evaluations), ['1', '2']);
    });
  });

  group('BuildCompatibilityPage', () {
    testWidgets('groups builds by category with exact units and percentages',
        (tester) async {
      final catalogRepository = FakeCatalogRepository();
      final inventory = FakeInventoryRepository();
      await pumpPage(tester,
          catalogRepository: catalogRepository,
          inventory: inventory,
          auth: FakeAuthUserSource(userA));
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(inventory.calls, [userA]);

      await answer(tester, catalogRepository, inventory);

      expect(find.text('Construibles (1)'), findsOneWidget);
      expect(find.text('Parciales (2)'), findsOneWidget);
      expect(find.text('Sin cobertura (1)'), findsOneWidget);
      expect(find.text('Sin información de piezas (1)'), findsOneWidget);
      expect(find.text('Datos no evaluables (1)'), findsNothing);
      expect(
          find.textContaining('no se reserva ninguna pieza'), findsOneWidget);
      expect(find.text('Tu inventario está vacío.'), findsNothing);

      expect(find.text('100% · 6/6 piezas · Construible'), findsOneWidget);
      expect(find.text('62% · 5/8 piezas · Incompleta'), findsOneWidget);
      expect(find.text('0% · 0/5 piezas · Incompleta'), findsOneWidget);
      expect(find.text('99% · 999/1000 piezas · Incompleta'), findsOneWidget);

      // Legacy builds without a BOM: no percentage, never buildable.
      final legacy = tileText(tester, legacy6.id);
      expect(legacy, contains('Sin información de piezas para evaluarla.'));
      expect(legacy, isNot(contains('%')));
      expect(legacy, isNot(contains('Construible')));
      expect(find.textContaining('No faltan piezas'), findsNothing);

      // Partials ranked by completeness: Casi (99.9%) above Puente (62.5%),
      // although the catalog lists Puente first.
      expect(tester.getTopLeft(find.text('Casi completa')).dy,
          lessThan(tester.getTopLeft(find.text('Puente')).dy));
      // Sections in a fixed order.
      expect(tester.getTopLeft(find.text('Construibles (1)')).dy,
          lessThan(tester.getTopLeft(find.text('Parciales (2)')).dy));
      expect(
          tester.getTopLeft(find.text('Sin cobertura (1)')).dy,
          lessThan(tester
              .getTopLeft(find.text('Sin información de piezas (1)'))
              .dy));
      expect(find.text('100%'), findsNothing);
    });

    testWidgets('a nearly complete build never reads 100%', (tester) async {
      final catalogRepository = FakeCatalogRepository();
      final inventory = FakeInventoryRepository();
      await pumpPage(tester,
          catalogRepository: catalogRepository,
          inventory: inventory,
          auth: FakeAuthUserSource(userA));
      await answer(tester, catalogRepository, inventory, builds: [
        build('b-big', 'Grande', [part('A', 10000)])
      ], items: [
        held('A', 9999)
      ]);

      expect(find.text('99% · 9999/10000 piezas · Incompleta'), findsOneWidget);
      expect(find.textContaining('100%'), findsNothing);
      expect(find.textContaining('Construible'), findsNothing);
    });

    testWidgets('expands the parts: one row per part, grouped quantities',
        (tester) async {
      final catalogRepository = FakeCatalogRepository();
      final inventory = FakeInventoryRepository();
      await pumpPage(tester,
          catalogRepository: catalogRepository,
          inventory: inventory,
          auth: FakeAuthUserSource(userA));
      await answer(tester, catalogRepository, inventory);
      expect(partRow('b-puente', '3001'), findsNothing);

      await tester.tap(find.text('Puente'));
      await tester.pumpAndSettle();

      // 3001 is listed twice in the BOM (3 + 4) with 5 held: one row, 5/7.
      final brick = partRow('b-puente', '3001');
      expect(brick, findsOneWidget);
      expect(inRow(brick, find.text('Brick 2 x 4')), findsOneWidget);
      expect(inRow(brick, find.text('Pieza 3001 · 5/7 cubiertas')),
          findsOneWidget);
      expect(inRow(brick, find.text('Faltan 2')), findsOneWidget);
      // Partly covered: still missing, never marked available.
      expect(inRow(brick, find.text('Disponible')), findsNothing);
      expect(inRow(brick, find.byIcon(Icons.check_circle)), findsNothing);
      expect(imagePaths, contains('parts/3001.png'));

      // No name in the catalog: a clear fallback, the image path is null.
      final unnamed = partRow('b-puente', '3004');
      expect(inRow(unnamed, find.text('Nombre no disponible')), findsOneWidget);
      expect(inRow(unnamed, find.text('Pieza 3004 · 0/1 cubiertas')),
          findsOneWidget);
      expect(inRow(unnamed, find.text('Faltan 1')), findsOneWidget);
      expect(imagePaths, contains(null));

      expect(find.text('Faltan 1000'), findsNothing,
          reason: 'other builds stay collapsed');

      await tester.tap(find.text('Casi completa'));
      await tester.pumpAndSettle();
      expect(inRow(partRow('b-casi', '3020'), find.text('Faltan 1')),
          findsOneWidget);
    });

    testWidgets('a 100% build expands with every part available',
        (tester) async {
      final catalogRepository = FakeCatalogRepository();
      final inventory = FakeInventoryRepository();
      await pumpPage(tester,
          catalogRepository: catalogRepository,
          inventory: inventory,
          auth: FakeAuthUserSource(userA));
      await answer(tester, catalogRepository, inventory);

      await tester.tap(find.text('Torre'));
      await tester.pumpAndSettle();

      // 3001: 5 held, 2 needed — the row shows what this build uses.
      for (final (partNumber, quantity) in [('3001', 2), ('3003', 4)]) {
        final row = partRow('b-torre', partNumber);
        expect(row, findsOneWidget);
        expect(inRow(row, find.text('Disponible')), findsOneWidget);
        expect(inRow(row, find.byIcon(Icons.check_circle)), findsOneWidget);
        expect(
            inRow(row,
                find.text('Pieza $partNumber · $quantity/$quantity cubiertas')),
            findsOneWidget);
      }
      expect(find.textContaining('Faltan'), findsNothing);
      expect(find.text('Faltan 0'), findsNothing);
    });

    testWidgets('missing parts come before available ones, each in BOM order',
        (tester) async {
      final catalogRepository = FakeCatalogRepository();
      final inventory = FakeInventoryRepository();
      await pumpPage(tester,
          catalogRepository: catalogRepository,
          inventory: inventory,
          auth: FakeAuthUserSource(userA));
      await answer(tester, catalogRepository, inventory, builds: [
        build('b-mix', 'Mixta', [
          part('A', 2),
          part('B', 3),
          part('C', 1),
          part('D', 1),
          part('B', 1),
        ]),
      ], items: [
        held('A', 50),
        held('B', 1),
        held('D', 1),
      ]);

      await tester.tap(find.text('Mixta'));
      await tester.pumpAndSettle();

      final order = ['B', 'C', 'A', 'D']
          .map((p) => tester.getTopLeft(partRow('b-mix', p)).dy)
          .toList();
      expect(order, orderedEquals([...order]..sort()));
      expect(inRow(partRow('b-mix', 'B'), find.text('Pieza B · 1/4 cubiertas')),
          findsOneWidget);
      expect(
          inRow(partRow('b-mix', 'B'), find.text('Faltan 3')), findsOneWidget);
      // 50 held, 2 needed: "cubiertas" counts this build's need, not stock.
      expect(inRow(partRow('b-mix', 'A'), find.text('Pieza A · 2/2 cubiertas')),
          findsOneWidget);
      expect(find.text('Disponible'), findsNWidgets(2));
    });

    testWidgets('every build shows its cover, BOM or not', (tester) async {
      final catalogRepository = FakeCatalogRepository();
      final inventory = FakeInventoryRepository();
      await pumpPage(tester,
          catalogRepository: catalogRepository,
          inventory: inventory,
          auth: FakeAuthUserSource(userA));
      await answer(tester, catalogRepository, inventory, builds: [
        build('b-ok', 'Con BOM', [part('3001', 1)], cover: 'builds/ok.png'),
        build('b-none', 'Sin BOM', const [], cover: 'builds/none.png'),
        build('b-bad', 'Rota', [part('3001', 0)], cover: 'builds/bad.png'),
        build('b-nocover', 'Sin portada', [part('3001', 1)]),
      ]);

      for (final (id, cover) in [
        ('b-ok', 'builds/ok.png'),
        ('b-none', 'builds/none.png'),
        ('b-bad', 'builds/bad.png'),
        ('b-nocover', null),
      ]) {
        expect(
            find.descendant(
                of: find.byKey(ValueKey('build-$id')),
                matching: find.byKey(ValueKey('cover-$cover'))),
            findsOneWidget,
            reason: id);
      }
      final size = tester.getSize(find.byKey(const ValueKey('cover-null')));
      expect(size, const Size(56, 56));
    });

    testWidgets('real wide and tall images stay whole inside their boxes',
        (tester) async {
      // Real PNGs with non-square proportions, decoded by the engine.
      final images = {
        'wide': Uint8List.fromList(
            img.encodePng(img.Image(width: 300, height: 100))),
        'tall': Uint8List.fromList(
            img.encodePng(img.Image(width: 100, height: 300))),
        'small-wide':
            Uint8List.fromList(img.encodePng(img.Image(width: 20, height: 10))),
      };
      // Drawn as the catalog builders draw them (BoxFit.contain).
      Widget real(BuildContext context, String? path) =>
          Image.memory(images[path]!, fit: BoxFit.contain);

      tester.view.physicalSize = const Size(360, 3000);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final catalogRepository = FakeCatalogRepository();
      final inventory = FakeInventoryRepository();
      await tester.pumpWidget(MaterialApp(
        home: BuildCompatibilityPage(
          catalogRepository: catalogRepository,
          inventoryRepository: inventory,
          authUserSource: FakeAuthUserSource(userA),
          partImageBuilder: real,
          coverImageBuilder: real,
        ),
      ));
      catalogRepository.pending.single.complete([
        build('b-wide', 'Horizontal', [part('W', 1, imagePath: 'wide')],
            cover: 'wide'),
        build(
            'b-tall',
            'Vertical',
            [
              part('T', 1, imagePath: 'tall'),
              part('S', 1, imagePath: 'small-wide')
            ],
            cover: 'tall'),
      ]);
      inventory.pending.single.complete([held('W', 1)]);
      await tester.pumpAndSettle();
      await tester.tap(find.text('Horizontal'));
      await tester.tap(find.text('Vertical'));
      await tester.pumpAndSettle();
      await tester.runAsync(() async {
        for (final element in find.byType(Image).evaluate()) {
          await precacheImage((element.widget as Image).image, element);
        }
      });
      await tester.pumpAndSettle();

      void expectWhole(Finder scope, double box, double aspect) {
        final raw = find.descendant(of: scope, matching: find.byType(RawImage));
        final render = tester.renderObject<RenderImage>(raw.first);
        expect(render.image, isNotNull, reason: 'decoded');
        expect(render.fit, BoxFit.contain);
        // The image's box is exactly the fixed square: nothing outside.
        expect(render.size, Size(box, box));
        final source = Size(
            render.image!.width.toDouble(), render.image!.height.toDouble());
        expect(source.width / source.height, closeTo(aspect, 1e-9));
        final drawn = applyBoxFit(BoxFit.contain, source, render.size);
        // Whole image (no source cropped), proportions kept, the longest
        // side fills the box, centred inside it.
        expect(drawn.source, source);
        expect(drawn.destination.width / drawn.destination.height,
            closeTo(aspect, 1e-9));
        expect(
            math.max(drawn.destination.width, drawn.destination.height), box);
        expect(drawn.destination.width, lessThanOrEqualTo(box));
        expect(drawn.destination.height, lessThanOrEqualTo(box));
        final placed = Alignment.center
            .inscribe(drawn.destination, Offset.zero & render.size);
        expect(placed.center.dx, closeTo(box / 2, 1e-9));
        expect(placed.center.dy, closeTo(box / 2, 1e-9));
      }

      expectWhole(find.byKey(const ValueKey('build-b-wide')), 56, 3);
      expectWhole(find.byKey(const ValueKey('build-b-tall')), 56, 1 / 3);
      expectWhole(partRow('b-wide', 'W'), 40, 3);
      expectWhole(partRow('b-tall', 'T'), 40, 1 / 3);
      // Smaller than its box: scaled up by its longest side, not left tiny.
      expectWhole(partRow('b-tall', 'S'), 40, 2);
      expect(tester.takeException(), isNull);
    });

    testWidgets('the catalog builders draw images whole (BoxFit.contain)',
        (tester) async {
      late Widget cover;
      late Widget piece;
      await tester.pumpWidget(MaterialApp(
        home: Builder(builder: (context) {
          // Built, not mounted: nothing is fetched.
          cover = catalogBuildCover(context, 'builds/torre.png');
          piece = catalogPartImage(context, 'parts/3001.png');
          return const SizedBox();
        }),
      ));
      expect(cover, isA<CachedNetworkImage>());
      expect((cover as CachedNetworkImage).fit, BoxFit.contain);
      expect((piece as CachedNetworkImage).fit, BoxFit.contain);
    });

    testWidgets('the default cover falls back to a neutral tile offline',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: Scaffold(
          body: Builder(
            builder: (context) => Column(children: [
              SizedBox(
                  width: 56,
                  height: 56,
                  child: catalogBuildCover(context, null)),
              SizedBox(
                  width: 56,
                  height: 56,
                  child: catalogBuildCover(context, ' ')),
            ]),
          ),
        ),
      ));
      expect(find.byIcon(Icons.view_in_ar_outlined), findsNWidgets(2));
    });

    testWidgets('fits a phone width with long names and expanded parts',
        (tester) async {
      final catalogRepository = FakeCatalogRepository();
      final inventory = FakeInventoryRepository();
      await pumpPage(tester,
          catalogRepository: catalogRepository,
          inventory: inventory,
          auth: FakeAuthUserSource(userA),
          size: const Size(360, 3000));
      const longName = 'Estación espacial modular con brazo robótico, '
          'hangar de naves y plataforma de lanzamiento';
      await answer(tester, catalogRepository, inventory, builds: [
        build('b-long', longName, [
          part('3001', 123456, name: longName),
          part('3003', 4, name: 'Ladrillo 2 x 2 con nombre bastante largo'),
        ]),
        build('b-long-ok', '$longName II', [part('3003', 4)]),
        build('b-long-none', '$longName III', const []),
      ], items: [
        held('3001', 99999),
        held('3003', 4),
      ]);

      await tester.tap(find.text(longName).first);
      await tester.pumpAndSettle();
      await tester.tap(find.text('$longName II'));
      await tester.pumpAndSettle();

      expect(tester.takeException(), isNull);
      expect(inRow(partRow('b-long', '3001'), find.text('Faltan 23457')),
          findsOneWidget);
      expect(inRow(partRow('b-long-ok', '3003'), find.text('Disponible')),
          findsOneWidget);
    });

    testWidgets('a confirmed empty inventory says so and evaluates at 0%',
        (tester) async {
      final catalogRepository = FakeCatalogRepository();
      final inventory = FakeInventoryRepository();
      await pumpPage(tester,
          catalogRepository: catalogRepository,
          inventory: inventory,
          auth: FakeAuthUserSource(userA));
      await answer(tester, catalogRepository, inventory, items: const []);

      expect(find.text('Tu inventario está vacío.'), findsOneWidget);
      expect(find.text('Construibles (1)'), findsNothing);
      expect(find.text('Parciales (2)'), findsNothing);
      expect(find.text('Sin cobertura (4)'), findsOneWidget);
      expect(find.text('Sin información de piezas (1)'), findsOneWidget);
      expect(find.text('0% · 0/6 piezas · Incompleta'), findsOneWidget);
    });

    testWidgets('an empty catalog is its own state', (tester) async {
      final catalogRepository = FakeCatalogRepository();
      final inventory = FakeInventoryRepository();
      await pumpPage(tester,
          catalogRepository: catalogRepository,
          inventory: inventory,
          auth: FakeAuthUserSource(userA));
      await answer(tester, catalogRepository, inventory, builds: const []);

      expect(find.text('El catálogo no tiene construcciones.'), findsOneWidget);
      expect(find.textContaining('vacío'), findsNothing);
    });

    testWidgets('invalid BOM data is shown as not evaluable', (tester) async {
      final catalogRepository = FakeCatalogRepository();
      final inventory = FakeInventoryRepository();
      await pumpPage(tester,
          catalogRepository: catalogRepository,
          inventory: inventory,
          auth: FakeAuthUserSource(userA));
      await answer(tester, catalogRepository, inventory, builds: [
        torre,
        build('b-rota', 'Rota', [part('3001', 2), part('3003', -1)]),
      ]);

      expect(find.text('Datos no evaluables (1)'), findsOneWidget);
      final broken = tileText(tester, 'b-rota');
      expect(broken, contains('no son válidos'));
      expect(broken, isNot(contains('%')));
      expect(find.text('Construibles (1)'), findsOneWidget);
    });

    testWidgets('without a session invites to sign in and reads nothing',
        (tester) async {
      final catalogRepository = FakeCatalogRepository();
      final inventory = FakeInventoryRepository();
      await pumpPage(tester,
          catalogRepository: catalogRepository,
          inventory: inventory,
          auth: FakeAuthUserSource(null));

      expect(find.widgetWithText(ElevatedButton, 'Iniciar sesión'),
          findsOneWidget);
      expect(catalogRepository.pending, isEmpty);
      expect(inventory.calls, isEmpty);
    });

    testWidgets('refresh re-reads the balances and re-evaluates',
        (tester) async {
      final catalogRepository = FakeCatalogRepository();
      final inventory = FakeInventoryRepository();
      await pumpPage(tester,
          catalogRepository: catalogRepository,
          inventory: inventory,
          auth: FakeAuthUserSource(userA));
      await answer(tester, catalogRepository, inventory);
      expect(find.text('Construibles (1)'), findsOneWidget);

      await tester.tap(find.byTooltip('Actualizar'));
      await tester.pump();
      expect(inventory.calls, [userA, userA]);
      expect(catalogRepository.pending, hasLength(2));
      // While reloading, the old results carry a progress bar on top and
      // the action is disabled.
      expect(
          tester
              .widget<IconButton>(
                  find.widgetWithIcon(IconButton, Icons.refresh))
              .onPressed,
          isNull);
      expect(find.byType(LinearProgressIndicator).first, findsOneWidget);
      expect(tester.getTopLeft(find.byType(LinearProgressIndicator).first).dy,
          lessThan(tester.getTopLeft(find.text('Construibles (1)')).dy));

      await answer(tester, catalogRepository, inventory, items: [
        held('3001', 7),
        held('3003', 4),
        held('3004', 1),
        held('3010', 5),
        held('3020', 1000),
      ]);

      expect(find.text('Construibles (4)'), findsOneWidget);
      expect(find.text('100% · 8/8 piezas · Construible'), findsOneWidget);
      expect(find.text('Parciales (2)'), findsNothing);
    });

    testWidgets('a failed inventory read is an error, never 0% or empty',
        (tester) async {
      final catalogRepository = FakeCatalogRepository();
      final inventory = FakeInventoryRepository();
      await pumpPage(tester,
          catalogRepository: catalogRepository,
          inventory: inventory,
          auth: FakeAuthUserSource(userA));
      catalogRepository.pending.last.complete(catalog);
      inventory.pending.last.completeError(Exception('network down'));
      await tester.pumpAndSettle();

      expect(find.text('No se pudo cargar tu inventario.'), findsOneWidget);
      expect(find.textContaining('%'), findsNothing);
      expect(find.text('Tu inventario está vacío.'), findsNothing);
      expect(find.textContaining('network down'), findsNothing);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Reintentar'));
      await tester.pump();
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(inventory.calls, [userA, userA]);

      await answer(tester, catalogRepository, inventory);
      expect(find.text('Construibles (1)'), findsOneWidget);
    });

    testWidgets('catalog failures are told apart from inventory failures',
        (tester) async {
      final catalogRepository = FakeCatalogRepository();
      final inventory = FakeInventoryRepository();
      await pumpPage(tester,
          catalogRepository: catalogRepository,
          inventory: inventory,
          auth: FakeAuthUserSource(userA));
      catalogRepository.pending.last.completeError(Exception('500'));
      inventory.pending.last.complete(balances);
      await tester.pumpAndSettle();
      expect(find.text('No se pudo cargar el catálogo de construcciones.'),
          findsOneWidget);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Reintentar'));
      await tester.pump();
      catalogRepository.pending.last.completeError(Exception('500'));
      inventory.pending.last.completeError(Exception('timeout'));
      await tester.pumpAndSettle();
      expect(find.text('No se pudieron cargar el catálogo ni tu inventario.'),
          findsOneWidget);
    });

    testWidgets('a failed refresh replaces the old results with the error',
        (tester) async {
      final catalogRepository = FakeCatalogRepository();
      final inventory = FakeInventoryRepository();
      await pumpPage(tester,
          catalogRepository: catalogRepository,
          inventory: inventory,
          auth: FakeAuthUserSource(userA));
      await answer(tester, catalogRepository, inventory);

      await tester.tap(find.byTooltip('Actualizar'));
      await tester.pump();
      catalogRepository.pending.last.complete(catalog);
      inventory.pending.last.completeError(Exception('timeout'));
      await tester.pumpAndSettle();

      expect(find.text('No se pudo cargar tu inventario.'), findsOneWidget);
      expect(find.text('Construibles (1)'), findsNothing);
      expect(find.textContaining('%'), findsNothing);
    });

    testWidgets('sign-out clears at once; another account loads its own',
        (tester) async {
      final catalogRepository = FakeCatalogRepository();
      final inventory = FakeInventoryRepository();
      final auth = FakeAuthUserSource(userA);
      await pumpPage(tester,
          catalogRepository: catalogRepository,
          inventory: inventory,
          auth: auth);
      await answer(tester, catalogRepository, inventory);
      expect(find.text('Construibles (1)'), findsOneWidget);

      auth.emit(null);
      await deliver(tester);
      expect(find.text('Construibles (1)'), findsNothing);
      expect(find.widgetWithText(ElevatedButton, 'Iniciar sesión'),
          findsOneWidget);

      auth.emit(userB);
      await deliver(tester);
      expect(inventory.calls, [userA, userB]);
      await answer(tester, catalogRepository, inventory, items: const []);
      expect(find.text('Tu inventario está vacío.'), findsOneWidget);
      expect(find.text('Construibles (1)'), findsNothing);
    });

    testWidgets('a late answer for the previous account is dropped',
        (tester) async {
      final catalogRepository = FakeCatalogRepository();
      final inventory = FakeInventoryRepository();
      final auth = FakeAuthUserSource(userA);
      await pumpPage(tester,
          catalogRepository: catalogRepository,
          inventory: inventory,
          auth: auth);

      auth.emit(userB);
      await deliver(tester);
      expect(inventory.calls, [userA, userB]);

      catalogRepository.pending[1].complete(catalog);
      inventory.pending[1].complete(const []);
      await tester.pumpAndSettle();
      catalogRepository.pending[0].complete(catalog);
      inventory.pending[0].complete(balances);
      await tester.pumpAndSettle();

      expect(find.text('Tu inventario está vacío.'), findsOneWidget);
      expect(find.text('Construibles (1)'), findsNothing);
    });

    testWidgets('an answer arriving after sign-out is not shown',
        (tester) async {
      final catalogRepository = FakeCatalogRepository();
      final inventory = FakeInventoryRepository();
      final auth = FakeAuthUserSource(userA);
      await pumpPage(tester,
          catalogRepository: catalogRepository,
          inventory: inventory,
          auth: auth);

      auth.emit(null);
      await deliver(tester);
      catalogRepository.pending.single.complete(catalog);
      inventory.pending.single.complete(balances);
      await tester.pumpAndSettle();

      expect(find.widgetWithText(ElevatedButton, 'Iniciar sesión'),
          findsOneWidget);
      expect(find.text('Construibles (1)'), findsNothing);
      expect(find.textContaining('%'), findsNothing);
    });

    testWidgets('A → sign-out → A drops the answer of the first session',
        (tester) async {
      final catalogRepository = FakeCatalogRepository();
      final inventory = FakeInventoryRepository();
      final auth = FakeAuthUserSource(userA);
      await pumpPage(tester,
          catalogRepository: catalogRepository,
          inventory: inventory,
          auth: auth);

      auth.emit(null);
      await deliver(tester);
      expect(find.widgetWithText(ElevatedButton, 'Iniciar sesión'),
          findsOneWidget);
      auth.emit(userA);
      await deliver(tester);
      expect(inventory.calls, [userA, userA]);

      // The first session's (stale) answer arrives late: still loading.
      catalogRepository.pending[0].complete(catalog);
      inventory.pending[0].complete(balances);
      await deliver(tester);
      expect(find.byType(CircularProgressIndicator), findsOneWidget);
      expect(find.text('Construibles (1)'), findsNothing);

      catalogRepository.pending[1].complete(catalog);
      inventory.pending[1].complete(const []);
      await tester.pumpAndSettle();
      expect(find.text('Tu inventario está vacío.'), findsOneWidget);
      expect(find.text('Construibles (1)'), findsNothing);
    });

    testWidgets('leaving during a load is safe and unsubscribes',
        (tester) async {
      final catalogRepository = FakeCatalogRepository();
      final inventory = FakeInventoryRepository();
      final auth = FakeAuthUserSource(userA);
      await pumpPage(tester,
          catalogRepository: catalogRepository,
          inventory: inventory,
          auth: auth);
      expect(auth.hasListeners, isTrue);

      await tester.pumpWidget(const MaterialApp(home: Text('fuera')));
      expect(auth.hasListeners, isFalse);

      await answer(tester, catalogRepository, inventory);
      expect(tester.takeException(), isNull);
      expect(find.text('fuera'), findsOneWidget);
    });
  });

  group('BuildCompatibilityController', () {
    test('an older reload answering last is ignored', () async {
      final catalogRepository = FakeCatalogRepository();
      final inventory = FakeInventoryRepository();
      final controller = BuildCompatibilityController(
        catalogRepository: catalogRepository,
        inventoryRepository: inventory,
        authUserSource: FakeAuthUserSource(userA),
      )..start();
      addTearDown(controller.dispose);

      final second = controller.refresh();
      catalogRepository.pending[1].complete(catalog);
      inventory.pending[1].complete(const []);
      await second;
      expect(controller.inventoryEmpty, isTrue);

      catalogRepository.pending[0].complete(catalog);
      inventory.pending[0].complete(balances);
      await pumpEventQueue();
      expect(controller.status, BuildCompatibilityStatus.ready);
      expect(controller.inventoryEmpty, isTrue);
      expect(controller.inCategory(BuildCategory.buildable), isEmpty);
    });

    test('a disposed controller ignores answers and notifies nobody', () async {
      final catalogRepository = FakeCatalogRepository();
      final inventory = FakeInventoryRepository();
      final auth = FakeAuthUserSource(userA);
      final controller = BuildCompatibilityController(
        catalogRepository: catalogRepository,
        inventoryRepository: inventory,
        authUserSource: auth,
      )..start();
      var notified = 0;
      controller.addListener(() => notified++);

      controller.dispose();
      expect(auth.hasListeners, isFalse);
      catalogRepository.pending.single.complete(catalog);
      inventory.pending.single.complete(balances);
      await pumpEventQueue();

      expect(notified, 0);
      expect(controller.status, BuildCompatibilityStatus.loading);
      expect(controller.evaluations, isEmpty);
    });

    test('sign-out clears the results on the auth event itself', () async {
      final catalogRepository = FakeCatalogRepository();
      final inventory = FakeInventoryRepository();
      final auth = FakeAuthUserSource(userA);
      final controller = BuildCompatibilityController(
        catalogRepository: catalogRepository,
        inventoryRepository: inventory,
        authUserSource: auth,
      )..start();
      addTearDown(controller.dispose);
      catalogRepository.pending.single.complete(catalog);
      inventory.pending.single.complete(balances);
      await pumpEventQueue();
      expect(controller.evaluations, hasLength(catalog.length));

      auth.emit(null);
      await Future<void>.value();
      expect(controller.status, BuildCompatibilityStatus.signedOut);
      expect(controller.evaluations, isEmpty);
      expect(controller.inventoryEmpty, isFalse);
    });

    test('ranks without touching the catalog list it was given', () async {
      final catalogRepository = FakeCatalogRepository();
      final inventory = FakeInventoryRepository();
      final controller = BuildCompatibilityController(
        catalogRepository: catalogRepository,
        inventoryRepository: inventory,
        authUserSource: FakeAuthUserSource(userA),
      )..start();
      addTearDown(controller.dispose);
      final given = List<CatalogBuild>.unmodifiable(catalog);

      catalogRepository.pending.single.complete(given);
      inventory.pending.single.complete(balances);
      await pumpEventQueue();

      expect(controller.status, BuildCompatibilityStatus.ready);
      expect([for (final b in given) b.id], [for (final b in catalog) b.id]);
      expect([for (final e in controller.evaluations) e.build.id],
          [for (final b in catalog) b.id]);
      expect([
        for (final e in controller.inCategory(BuildCategory.partial)) e.build.id
      ], [
        casi.id,
        puente.id
      ]);
    });

    test('the inputs given to the engine are not consumed between builds',
        () async {
      final catalogRepository = FakeCatalogRepository();
      final inventory = FakeInventoryRepository();
      final controller = BuildCompatibilityController(
        catalogRepository: catalogRepository,
        inventoryRepository: inventory,
        authUserSource: FakeAuthUserSource(userA),
      )..start();
      addTearDown(controller.dispose);

      catalogRepository.pending.single.complete([
        build('b-1', 'Uno', [part('A', 3)]),
        build('b-2', 'Dos', [part('A', 3)]),
      ]);
      inventory.pending.single.complete([held('A', 3)]);
      await pumpEventQueue();

      expect(controller.inCategory(BuildCategory.buildable), hasLength(2));
    });
  });

  group('«Descubrir» entry point', () {
    late GlobalKey<NavigatorState> rootKey;
    late GlobalKey<NavigatorState> tabKey;

    /// SearchMainPage inside its own tab navigator, as the bottom bar does.
    Future<void> pumpDiscover(
      WidgetTester tester, {
      required FakeCatalogRepository catalogRepository,
      required FakeInventoryRepository inventory,
      required FakeAuthUserSource auth,
    }) async {
      tester.view.physicalSize = const Size(900, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      rootKey = GlobalKey<NavigatorState>();
      tabKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(
        navigatorKey: rootKey,
        home: Navigator(
          key: tabKey,
          onGenerateInitialRoutes: (navigator, initialRoute) => [
            MaterialPageRoute<void>(
              builder: (context) => SearchMainPage(
                catalogRepository: catalogRepository,
                inventoryRepository: inventory,
                authUserSource: auth,
                partImageBuilder: partImage,
                coverImageBuilder: coverImage,
              ),
            ),
          ],
        ),
      ));
      // The search page's own catalog read (recommendations).
      catalogRepository.pending.single.complete(const []);
      await tester.pumpAndSettle();
    }

    const cardTitle = 'Buscar construcciones disponibles';

    test('the bottom bar tab is labelled «Descubrir»', () {
      final titles = [
        for (final item in PersistentBottomBarScaffold().items) item.title
      ];
      expect(titles, ['Inicio', 'Mis modelos', 'Descubrir', 'Perfil']);
    });

    testWidgets('the card stands out in the app primary colour, readable',
        (tester) async {
      tester.view.physicalSize = const Size(900, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      final catalogRepository = FakeCatalogRepository();
      // The theme lib/main.dart gives the app.
      final theme = ThemeData(
          colorScheme: ColorScheme.fromSeed(seedColor: Colors.orangeAccent));
      await tester.pumpWidget(MaterialApp(
        theme: theme,
        home: SearchMainPage(
          catalogRepository: catalogRepository,
          inventoryRepository: FakeInventoryRepository(),
          authUserSource: FakeAuthUserSource(null),
        ),
      ));
      catalogRepository.pending.single.complete(const []);
      await tester.pumpAndSettle();

      final scheme = theme.colorScheme;
      final card = find.byKey(const ValueKey('compatibility-card'));
      expect(tester.widget<Card>(card).color, scheme.primary);
      final tile = tester.widget<ListTile>(
          find.descendant(of: card, matching: find.byType(ListTile)));
      expect(tile.textColor, scheme.onPrimary);
      expect(tile.iconColor, scheme.onPrimary);
      // The rendered text really uses that colour.
      final title = tester.widget<RichText>(
          find.descendant(of: card, matching: find.byType(RichText)).first);
      expect(title.text.style?.color, scheme.onPrimary);

      double contrast(Color a, Color b) {
        final la = a.computeLuminance() + 0.05;
        final lb = b.computeLuminance() + 0.05;
        return la > lb ? la / lb : lb / la;
      }

      // WCAG AA for normal text.
      expect(contrast(scheme.primary, scheme.onPrimary),
          greaterThanOrEqualTo(4.5));
      // Position kept: still right above «Recomendaciones».
      expect(tester.getTopLeft(card).dy,
          lessThan(tester.getTopLeft(find.text('Recomendaciones')).dy));
    });

    testWidgets('titled «Descubrir», the card sits above «Recomendaciones»',
        (tester) async {
      final inventory = FakeInventoryRepository();
      await pumpDiscover(tester,
          catalogRepository: FakeCatalogRepository(),
          inventory: inventory,
          auth: FakeAuthUserSource(userA));

      expect(find.widgetWithText(AppBar, 'Descubrir'), findsOneWidget);
      expect(find.widgetWithText(AppBar, 'Buscar'), findsNothing);
      expect(find.text('Consulta qué puedes construir con tu inventario'),
          findsOneWidget);
      expect(tester.getTopLeft(find.text(cardTitle)).dy,
          lessThan(tester.getTopLeft(find.text('Recomendaciones')).dy));
      // The search still works on the catalog.
      expect(find.byType(SearchBar), findsOneWidget);
      expect(inventory.calls, isEmpty, reason: 'nothing read before the tap');
    });

    testWidgets('opens compatibility inside the tab navigator', (tester) async {
      final catalogRepository = FakeCatalogRepository();
      final inventory = FakeInventoryRepository();
      await pumpDiscover(tester,
          catalogRepository: catalogRepository,
          inventory: inventory,
          auth: FakeAuthUserSource(userA));

      await tester.tap(find.text(cardTitle));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));

      expect(find.widgetWithText(AppBar, 'Construcciones con mi inventario'),
          findsOneWidget);
      expect(tabKey.currentState!.canPop(), isTrue);
      expect(rootKey.currentState!.canPop(), isFalse);
      // It reads catalog and balances itself.
      expect(inventory.calls, [userA]);
      expect(catalogRepository.pending, hasLength(2));

      await answer(tester, catalogRepository, inventory, items: const []);
      expect(find.text('Tu inventario está vacío.'), findsOneWidget);
      expect(find.text('Sin cobertura (4)'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Descubrir'), findsOneWidget);
    });

    testWidgets('without a session it invites to sign in and reads nothing',
        (tester) async {
      final catalogRepository = FakeCatalogRepository();
      final inventory = FakeInventoryRepository();
      await pumpDiscover(tester,
          catalogRepository: catalogRepository,
          inventory: inventory,
          auth: FakeAuthUserSource(null));

      await tester.tap(find.text(cardTitle));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(ElevatedButton, 'Iniciar sesión'),
          findsOneWidget);
      expect(inventory.calls, isEmpty);
      expect(catalogRepository.pending, hasLength(1),
          reason: 'only the recommendations read');
    });
  });

  group('«Mi inventario»', () {
    testWidgets('no longer offers the builds screen', (tester) async {
      final inventory = FakeInventoryRepository();
      await tester.pumpWidget(MaterialApp(
        home: InventoryPage(
          repository: inventory,
          authUserSource: FakeAuthUserSource(userA),
          partImageBuilder: partImage,
        ),
      ));
      inventory.pending.single.complete(const []);
      await tester.pump();

      expect(find.text('Tu inventario está vacío.'), findsOneWidget);
      expect(find.byTooltip('Construcciones con mi inventario'), findsNothing);
      expect(find.byIcon(Icons.construction), findsNothing);
      // Adjustments, history and pending scans stay.
      expect(find.byTooltip('Escaneos pendientes'), findsOneWidget);
      expect(find.text('Ajustar'), findsOneWidget);
    });
  });
}
