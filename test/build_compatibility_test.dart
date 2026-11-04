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
import 'package:camera_test_app/data/build_theme_repository.dart';
import 'package:camera_test_app/ui/build/build_page.dart';
import 'package:camera_test_app/ui/theme/graphite_theme.dart';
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

  /// What getBuildById (the model detail) finds: the last catalog answered.
  List<CatalogBuild> known = const [];

  @override
  Future<List<CatalogBuild>> listBuilds() {
    final completer = Completer<List<CatalogBuild>>();
    pending.add(completer);
    return completer.future;
  }

  @override
  Future<CatalogBuild?> getBuildById(String id) async =>
      known.where((b) => b.id == id).firstOrNull;
}

class FakeThemeRepository implements BuildThemeRepository {
  FakeThemeRepository(this.themes);
  final List<BuildTheme> themes;

  @override
  bool get isProvisional => true;

  @override
  Future<List<BuildTheme>> listThemes() async => themes;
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

/// A part row of the open model detail ([buildId] names the build only for
/// readability: one detail is open at a time).
Finder partRow(String buildId, String partNumber) =>
    find.byKey(ValueKey('required-$partNumber'));

Finder inRow(Finder row, Finder matching) =>
    find.descendant(of: row, matching: matching);

Future<void> answer(
  WidgetTester tester,
  FakeCatalogRepository catalogRepository,
  FakeInventoryRepository inventory, {
  List<CatalogBuild>? builds,
  List<InventoryItem>? items,
}) async {
  catalogRepository.known = builds ?? catalog;
  catalogRepository.pending.last.complete(builds ?? catalog);
  inventory.pending.last.complete(items ?? balances);
  await tester.pumpAndSettle();
}

/// Taps a build of the list: its single detail opens and reads the
/// balances again, answered with [items].
Future<void> openDetail(
  WidgetTester tester,
  FakeInventoryRepository inventory,
  String name, {
  List<InventoryItem>? items,
}) async {
  await tester.tap(find.text(name));
  await tester.pump();
  await tester.pump(const Duration(milliseconds: 500));
  inventory.pending.last.complete(items ?? balances);
  await tester.pumpAndSettle();
}

Future<void> closeDetail(WidgetTester tester) async {
  await tester.pageBack();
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

      expect(find.text('100% · 6 de 6 piezas'), findsOneWidget);
      expect(find.text('62% · 5 de 8 piezas'), findsOneWidget);
      expect(find.text('0% · 0 de 5 piezas'), findsOneWidget);
      expect(find.text('99% · 999 de 1000 piezas'), findsOneWidget);

      // Legacy builds without a BOM: no percentage, never buildable.
      final legacy = tileText(tester, legacy6.id);
      expect(legacy, contains('Sin información de piezas'));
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

      expect(find.text('99% · 9999 de 10000 piezas'), findsOneWidget);
      expect(find.textContaining('100%'), findsNothing);
      expect(find.textContaining('Construible'), findsNothing);
    });

    testWidgets('the detail lists every part once, grouped, with stock',
        (tester) async {
      final catalogRepository = FakeCatalogRepository();
      final inventory = FakeInventoryRepository();
      await pumpPage(tester,
          catalogRepository: catalogRepository,
          inventory: inventory,
          auth: FakeAuthUserSource(userA));
      await answer(tester, catalogRepository, inventory);
      // The list never expands parts inside the page.
      expect(partRow('b-puente', '3001'), findsNothing);
      expect(find.text('Faltan 3 piezas de 2 tipos'), findsOneWidget);

      await openDetail(tester, inventory, 'Puente');

      expect(find.text('Con tu inventario'), findsOneWidget);
      expect(find.text('62% · 5 de 8 piezas'), findsOneWidget);
      // 3001 is listed twice in the BOM (3 + 4) with 5 held: one row.
      final brick = partRow('b-puente', '3001');
      expect(brick, findsOneWidget);
      expect(inRow(brick, find.text('Brick 2 × 4')), findsOneWidget);
      expect(inRow(brick, find.text('Ref. 3001')), findsOneWidget);
      expect(inRow(brick, find.text('Necesita 7')), findsOneWidget);
      expect(inRow(brick, find.text('Tienes 5')), findsOneWidget);
      expect(inRow(brick, find.text('Faltan 2')), findsOneWidget);
      // Partly covered: still missing, never marked complete.
      expect(inRow(brick, find.text('Completa')), findsNothing);
      expect(inRow(brick, find.byIcon(Icons.check_circle)), findsNothing);
      expect(imagePaths, contains('parts/3001.png'));

      // No name in the catalog: a readable fallback, the image path null.
      final unnamed = partRow('b-puente', '3004');
      expect(inRow(unnamed, find.text('Pieza 3004')), findsOneWidget);
      expect(inRow(unnamed, find.text('Tienes 0')), findsOneWidget);
      expect(inRow(unnamed, find.text('Faltan 1')), findsOneWidget);
      expect(imagePaths, contains(null));

      await closeDetail(tester);
      await openDetail(tester, inventory, 'Casi completa');
      expect(inRow(partRow('b-casi', '3020'), find.text('Faltan 1')),
          findsOneWidget);
    });

    testWidgets('a 100% build lists every part complete, with real stock',
        (tester) async {
      final catalogRepository = FakeCatalogRepository();
      final inventory = FakeInventoryRepository();
      await pumpPage(tester,
          catalogRepository: catalogRepository,
          inventory: inventory,
          auth: FakeAuthUserSource(userA));
      await answer(tester, catalogRepository, inventory);

      await openDetail(tester, inventory, 'Torre');

      // 3001: 5 held, 2 needed — the stock is shown as it is.
      for (final (partNumber, needed, heldUnits) in [
        ('3001', 2, 5),
        ('3003', 4, 4)
      ]) {
        final row = partRow('b-torre', partNumber);
        expect(row, findsOneWidget);
        expect(inRow(row, find.text('Completa')), findsOneWidget);
        expect(inRow(row, find.byIcon(Icons.check_circle)), findsOneWidget);
        expect(inRow(row, find.text('Necesita $needed')), findsOneWidget);
        expect(inRow(row, find.text('Tienes $heldUnits')), findsOneWidget);
      }
      expect(find.text('100% · 6 de 6 piezas'), findsOneWidget);
      expect(find.textContaining('Faltan'), findsNothing);
    });

    testWidgets('missing parts come before available ones, each in BOM order',
        (tester) async {
      final catalogRepository = FakeCatalogRepository();
      final inventory = FakeInventoryRepository();
      await pumpPage(tester,
          catalogRepository: catalogRepository,
          inventory: inventory,
          auth: FakeAuthUserSource(userA));
      final mixta = build('b-mix', 'Mixta', [
        part('A', 2),
        part('B', 3),
        part('C', 1),
        part('D', 1),
        part('B', 1),
      ]);
      final stock = [held('A', 50), held('B', 1), held('D', 1)];
      await answer(tester, catalogRepository, inventory,
          builds: [mixta], items: stock);

      await openDetail(tester, inventory, 'Mixta', items: stock);

      final order = ['B', 'C', 'A', 'D']
          .map((p) => tester.getTopLeft(partRow('b-mix', p)).dy)
          .toList();
      expect(order, orderedEquals([...order]..sort()));
      expect(inRow(partRow('b-mix', 'B'), find.text('Necesita 4')),
          findsOneWidget);
      expect(
          inRow(partRow('b-mix', 'B'), find.text('Faltan 3')), findsOneWidget);
      // 50 held, 2 needed: the coverage counts this build's need, the row
      // shows the real stock.
      expect(
          inRow(partRow('b-mix', 'A'), find.text('Tienes 50')), findsOneWidget);
      expect(find.text('Completa'), findsNWidgets(2));
      // A 2 + B 1 + C 0 + D 1 of 2 + 4 + 1 + 1.
      expect(find.text('50% · 4 de 8 piezas'), findsOneWidget);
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
      catalogRepository.known = [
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
      ];

      Future<void> decodeAll() async {
        await tester.runAsync(() async {
          for (final element in find.byType(Image).evaluate()) {
            await precacheImage((element.widget as Image).image, element);
          }
        });
        await tester.pumpAndSettle();
      }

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

      await decodeAll();
      expectWhole(find.byKey(const ValueKey('build-b-wide')), 56, 3);
      expectWhole(find.byKey(const ValueKey('build-b-tall')), 56, 1 / 3);

      // In the detail, each part sits in a 56 dp tile (44 dp image box).
      await openDetail(tester, inventory, 'Horizontal', items: [held('W', 1)]);
      await decodeAll();
      expectWhole(partRow('b-wide', 'W'), 44, 3);
      await closeDetail(tester);
      await openDetail(tester, inventory, 'Vertical', items: [held('W', 1)]);
      await decodeAll();
      expectWhole(partRow('b-tall', 'T'), 44, 1 / 3);
      // Smaller than its box: scaled up by its longest side, not left tiny.
      expectWhole(partRow('b-tall', 'S'), 44, 2);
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

    testWidgets('fits a phone width with long names, list and detail',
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

      final stock = [held('3001', 99999), held('3003', 4)];
      await openDetail(tester, inventory, longName, items: stock);
      expect(tester.takeException(), isNull);
      expect(inRow(partRow('b-long', '3001'), find.text('Faltan 23457')),
          findsOneWidget);
      await closeDetail(tester);
      await openDetail(tester, inventory, '$longName II', items: stock);
      expect(tester.takeException(), isNull);
      expect(inRow(partRow('b-long-ok', '3003'), find.text('Completa')),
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
      expect(find.text('0% · 0 de 6 piezas'), findsOneWidget);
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
      expect(find.text('100% · 8 de 8 piezas'), findsOneWidget);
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

  group('«Construir»', () {
    late GlobalKey<NavigatorState> rootKey;
    late GlobalKey<NavigatorState> tabKey;

    /// BuildPage inside its own tab navigator, as the bottom bar does.
    Future<void> pumpBuild(
      WidgetTester tester, {
      required FakeCatalogRepository catalogRepository,
      required FakeInventoryRepository inventory,
      required FakeAuthUserSource auth,
      List<BuildTheme> themes = const [],
    }) async {
      tester.view.physicalSize = const Size(900, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);
      rootKey = GlobalKey<NavigatorState>();
      tabKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(
        navigatorKey: rootKey,
        theme: buildGraphiteTheme(Brightness.light),
        home: Navigator(
          key: tabKey,
          onGenerateInitialRoutes: (navigator, initialRoute) => [
            MaterialPageRoute<void>(
              builder: (context) => BuildPage(
                catalogRepository: catalogRepository,
                inventoryRepository: inventory,
                authUserSource: auth,
                themeRepository: FakeThemeRepository(themes),
                partImageBuilder: partImage,
                coverImageBuilder: coverImage,
              ),
            ),
          ],
        ),
      ));
      // Explorar's own catalog read.
      catalogRepository.known = catalog;
      catalogRepository.pending.single.complete(catalog);
      await tester.pumpAndSettle();
    }

    test('the bottom bar reads Inicio · Construir · Inventario · Perfil', () {
      final titles = [
        for (final item in PersistentBottomBarScaffold().items) item.title
      ];
      expect(titles, ['Inicio', 'Construir', 'Inventario', 'Perfil']);
    });

    testWidgets('Explorar · Con mis piezas · Guardados, in that order',
        (tester) async {
      final inventory = FakeInventoryRepository();
      await pumpBuild(tester,
          catalogRepository: FakeCatalogRepository(),
          inventory: inventory,
          auth: FakeAuthUserSource(userA));

      final tabs = ['Explorar', 'Con mis piezas', 'Guardados']
          .map((t) => tester.getTopLeft(find.widgetWithText(Tab, t)).dx)
          .toList();
      expect(tabs, orderedEquals([...tabs]..sort()));
      expect(find.text('Construir'), findsOneWidget);
      expect(inventory.calls, isEmpty,
          reason: 'the inventory is read only for «Con mis piezas»');
    });

    testWidgets('Con mis piezas ranks with the inventory, inside the tab',
        (tester) async {
      final catalogRepository = FakeCatalogRepository();
      final inventory = FakeInventoryRepository();
      await pumpBuild(tester,
          catalogRepository: catalogRepository,
          inventory: inventory,
          auth: FakeAuthUserSource(userA));

      await tester.tap(find.text('Con mis piezas'));
      await tester.pump();
      await tester.pump(const Duration(seconds: 1));
      // It reads catalog and balances itself.
      expect(inventory.calls, [userA]);
      expect(catalogRepository.pending, hasLength(2));

      await answer(tester, catalogRepository, inventory, items: const []);
      expect(find.text('Tu inventario está vacío.'), findsOneWidget);
      expect(find.text('Sin cobertura (4)'), findsOneWidget);

      // A build opens its single detail on this tab's navigator.
      await openDetail(tester, inventory, 'Torre', items: const []);
      expect(find.text('Con tu inventario'), findsOneWidget);
      expect(tabKey.currentState!.canPop(), isTrue);
      expect(rootKey.currentState!.canPop(), isFalse);
    });

    testWidgets('without a session Con mis piezas invites to sign in',
        (tester) async {
      final catalogRepository = FakeCatalogRepository();
      final inventory = FakeInventoryRepository();
      await pumpBuild(tester,
          catalogRepository: catalogRepository,
          inventory: inventory,
          auth: FakeAuthUserSource(null));

      await tester.tap(find.text('Con mis piezas'));
      await tester.pumpAndSettle();

      expect(find.widgetWithText(ElevatedButton, 'Iniciar sesión'),
          findsOneWidget);
      expect(inventory.calls, isEmpty);
      expect(catalogRepository.pending, hasLength(1),
          reason: 'only Explorar read the catalog');
    });

    testWidgets('Explorar shows only themes with real models and searches',
        (tester) async {
      await pumpBuild(tester,
          catalogRepository: FakeCatalogRepository(),
          inventory: FakeInventoryRepository(),
          auth: FakeAuthUserSource(null),
          themes: [
            BuildTheme(
                id: 'naturaleza', name: 'Naturaleza', buildIds: [torre.id]),
            const BuildTheme(id: 'objetos', name: 'Objetos', buildIds: []),
          ]);

      expect(find.text('Temáticas'), findsOneWidget);
      expect(find.text('Naturaleza'), findsOneWidget);
      expect(find.text('Objetos'), findsNothing, reason: 'no real models');
      expect(find.text('Todos los modelos'), findsOneWidget);
      expect(find.text('Puente'), findsOneWidget);

      await tester.enterText(
          find.byKey(const ValueKey('explore-search')), 'pue');
      await tester.pumpAndSettle();
      expect(find.text('Puente'), findsOneWidget);
      expect(find.text('Torre'), findsNothing);
      expect(find.text('Temáticas'), findsNothing);

      await tester.enterText(find.byKey(const ValueKey('explore-search')), '');
      await tester.pumpAndSettle();
      await tester.tap(find.text('Naturaleza'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Naturaleza'), findsOneWidget);
      expect(find.text('Torre'), findsOneWidget);
      expect(find.text('Puente'), findsNothing);
    });

    test('Grafito keeps text and actions readable in both themes', () {
      double contrast(Color a, Color b) {
        final la = a.computeLuminance() + 0.05;
        final lb = b.computeLuminance() + 0.05;
        return la > lb ? la / lb : lb / la;
      }

      for (final g in [GraphiteColors.light, GraphiteColors.dark]) {
        // WCAG AA for normal text.
        expect(contrast(g.action, g.onAction), greaterThanOrEqualTo(4.5));
        expect(
            contrast(g.background, g.textPrimary), greaterThanOrEqualTo(4.5));
        expect(
            contrast(g.background, g.textSecondary), greaterThanOrEqualTo(4.5));
        expect(contrast(g.surface, g.textSecondary), greaterThanOrEqualTo(4.5));
        expect(contrast(g.topBar, g.onTopBar), greaterThanOrEqualTo(4.5));
      }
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
