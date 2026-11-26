import 'dart:async';

import 'package:camera_test_app/data/inventory_repository.dart';
import 'package:camera_test_app/ui/scan/part_picker_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/inventory_fakes.dart';

const catalog = [
  CatalogPart(partNumber: '3001', name: 'Brick 2 x 4', imagePath: 'p/3001'),
  CatalogPart(partNumber: '3003', name: 'Brick 2 x 2', imagePath: 'p/3003'),
  CatalogPart(partNumber: '3023', name: 'Plate 1 x 2', imagePath: 'p/3023'),
  CatalogPart(partNumber: '3040', name: 'Slope Brick 2 x 1', imagePath: null),
  CatalogPart(partNumber: '30010', name: 'Panel 1 x 2 x 3', imagePath: null),
];

void main() {
  group('filterCatalogParts', () {
    List<String> numbers(String query) => [
          for (final part in filterCatalogParts(catalog, query))
            part.partNumber,
        ];

    test('a blank query keeps the whole catalog, in order', () {
      expect(numbers(''), ['3001', '3003', '3023', '3040', '30010']);
      expect(numbers('   '), hasLength(5));
    });

    test('matches names, ignoring case and spaces', () {
      expect(numbers('Brick'), ['3001', '3003', '3040']);
      expect(numbers('brick'), ['3001', '3003', '3040']);
      expect(numbers('2x4'), ['3001']);
      expect(numbers('brick 2 x 2'), ['3003']);
      expect(numbers('slope'), ['3040']);
    });

    test('an exact number comes first, then numbers starting with it', () {
      expect(numbers('3001'), ['3001', '30010']);
      expect(numbers('300'), ['3001', '3003', '30010']);
      expect(numbers('023'), ['3023']);
    });

    test('no match gives an empty list', () {
      expect(numbers('technic'), isEmpty);
    });
  });

  group('PartPickerPage', () {
    late FakeInventoryRepository repository;
    late List<String?> imagesBuilt;
    CatalogPart? picked;

    Future<void> pumpPicker(WidgetTester tester) async {
      imagesBuilt = [];
      picked = null;
      final navigatorKey = GlobalKey<NavigatorState>();
      await tester.pumpWidget(MaterialApp(
        navigatorKey: navigatorKey,
        home: const Scaffold(body: Text('base')),
      ));
      unawaited(navigatorKey.currentState!
          .push<CatalogPart>(MaterialPageRoute(
            builder: (context) => PartPickerPage(
              repository: repository,
              title: 'Corregir detección',
              partImageBuilder: (context, imagePath) {
                imagesBuilt.add(imagePath);
                return SizedBox(key: ValueKey('image-$imagePath'));
              },
            ),
          ))
          .then((part) => picked = part));
      await tester.pumpAndSettle();
    }

    Finder tile(String number) => find.byKey(ValueKey('catalog-part-$number'));

    setUp(() => repository = FakeInventoryRepository()..catalog = catalog);

    testWidgets('opens with every catalog part and its photo', (tester) async {
      await pumpPicker(tester);

      expect(repository.catalogCalls, 1);
      expect(repository.searches, isEmpty);
      for (final part in catalog) {
        expect(tile(part.partNumber), findsOneWidget);
      }
      expect(
          find.descendant(
              of: tile('3001'),
              matching: find.byKey(const ValueKey('image-p/3001'))),
          findsOneWidget);
      expect(
          find.descendant(of: tile('3001'), matching: find.text('Brick 2 x 4')),
          findsOneWidget);
      expect(find.text('Pieza 3001'), findsOneWidget);
    });

    testWidgets('typing filters by name or number; clearing shows all again',
        (tester) async {
      await pumpPicker(tester);

      await tester.enterText(find.byType(TextField), 'Brick');
      await tester.pump();
      expect(tile('3001'), findsOneWidget);
      expect(tile('3003'), findsOneWidget);
      expect(tile('3040'), findsOneWidget);
      expect(tile('3023'), findsNothing);

      await tester.enterText(find.byType(TextField), '3001');
      await tester.pump();
      expect(tile('3001'), findsOneWidget);
      expect(tile('30010'), findsOneWidget);
      expect(tester.getTopLeft(tile('3001')).dy,
          lessThan(tester.getTopLeft(tile('30010')).dy));
      expect(tile('3003'), findsNothing);

      await tester.enterText(find.byType(TextField), 'technic');
      await tester.pump();
      expect(find.text('Ninguna pieza del catálogo coincide con "technic".'),
          findsOneWidget);

      await tester.tap(find.byTooltip('Borrar búsqueda'));
      await tester.pump();
      for (final part in catalog) {
        expect(tile(part.partNumber), findsOneWidget);
      }
      // Filtering is local: the catalog was read once.
      expect(repository.catalogCalls, 1);
      expect(repository.searches, isEmpty);
    });

    testWidgets('tapping a part returns it', (tester) async {
      await pumpPicker(tester);
      await tester.enterText(find.byType(TextField), 'plate');
      await tester.pump();
      await tester.tap(tile('3023'));
      await tester.pumpAndSettle();
      expect(picked?.partNumber, '3023');
      expect(find.text('base'), findsOneWidget);
    });

    testWidgets('a failed load can be retried', (tester) async {
      var attempts = 0;
      repository.catalogHandler = () async {
        attempts++;
        if (attempts == 1) throw Exception('offline');
        return catalog;
      };
      await pumpPicker(tester);
      expect(find.text('No se pudo cargar el catálogo. Revisa tu conexión.'),
          findsOneWidget);
      expect(tile('3001'), findsNothing);

      await tester.tap(find.text('Reintentar'));
      await tester.pumpAndSettle();
      expect(tile('3001'), findsOneWidget);
      expect(attempts, 2);
    });

    testWidgets('an empty catalog says so', (tester) async {
      repository.catalog = const [];
      await pumpPicker(tester);
      expect(find.text('El catálogo no tiene piezas.'), findsOneWidget);
    });
  });
}
