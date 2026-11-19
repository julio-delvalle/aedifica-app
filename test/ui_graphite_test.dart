// Offline tests for the Grafito redesign: the save-to-collection flow, the
// centred action dialogs, the model detail's two coverage sources, Inicio,
// Guardados and the appearance choice. Every repository, picker and image
// is a fake; nothing initializes Supabase or touches the network.

import 'dart:async';
import 'dart:io';

import 'package:camera_test_app/config/appearance_controller.dart';
import 'package:camera_test_app/data/catalog_repository.dart';
import 'package:camera_test_app/data/inventory_repository.dart';
import 'package:camera_test_app/data/saved_models_repository.dart';
import 'package:camera_test_app/data/scan_repository.dart';
import 'package:camera_test_app/data/supabase_saved_models_repository.dart';
import 'package:camera_test_app/ui/bottom_navbar.dart';
import 'package:camera_test_app/ui/build/saved_view.dart';
import 'package:camera_test_app/ui/home/home_page.dart';
import 'package:camera_test_app/ui/home/photo_flows.dart';
import 'package:camera_test_app/ui/legoModelDetail/lego_model_detail_page.dart';
import 'package:camera_test_app/ui/models/lego_build_model.dart';
import 'package:camera_test_app/ui/profile/profile_page.dart';
import 'package:camera_test_app/ui/scan/photo_scan_page.dart';
import 'package:camera_test_app/ui/saved/saved_models_controller.dart';
import 'package:camera_test_app/ui/theme/graphite_theme.dart';
import 'package:camera_test_app/ui/widgets/graphite_widgets.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;
import 'package:image_picker/image_picker.dart';

import 'support/inventory_fakes.dart';
import 'support/scan_fakes.dart';

const userA = 'u1';

CatalogPartRequirement req(String partNumber, int quantity, [String? name]) =>
    CatalogPartRequirement(
      partNumber: partNumber,
      name: name ?? '',
      imagePath: null,
      quantityRequired: quantity,
    );

CatalogBuild model(String id, String name, List<CatalogPartRequirement> r) =>
    CatalogBuild(
      id: id,
      legacyId: null,
      name: name,
      description: 'Descripción de $name',
      coverImagePath: null,
      manualPath: null,
      sourceUrl: null,
      totalPieces: r.fold(0, (s, x) => s + x.quantityRequired),
      hasBom: r.isNotEmpty,
      requirements: r,
    );

final torre = model('b-torre', 'Torre',
    [req('3001', 2, 'Brick 2 x 4'), req('3003', 4, 'Brick 2 x 2')]);
final puente = model('b-puente', 'Puente', [req('3001', 10, 'Brick 2 x 4')]);
final banco = model('b-banco', 'Banco', const []);
final catalog = [torre, puente, banco];

/// Answers at once.
class InstantCatalog implements CatalogRepository {
  InstantCatalog(this.builds);
  final List<CatalogBuild> builds;
  int listCalls = 0;

  @override
  Future<List<CatalogBuild>> listBuilds() async {
    listCalls++;
    return builds;
  }

  @override
  Future<CatalogBuild?> getBuildById(String id) async =>
      builds.where((b) => b.id == id).firstOrNull;
}

InventoryItem held(String partNumber, int quantity) => InventoryItem(
    partNumber: partNumber, quantity: quantity, name: null, imagePath: null);

Widget noImage(BuildContext context, String? path) =>
    const Icon(Icons.extension);

/// Completes every inventory read still pending with [items].
Future<void> answerInventory(
  WidgetTester tester,
  FakeInventoryRepository inventory,
  List<InventoryItem> items,
) async {
  for (final completer in inventory.pending) {
    if (!completer.isCompleted) completer.complete(items);
  }
  await tester.pumpAndSettle();
}

/// Records every call; [failMembership] makes organising fail.
class RecordingSavedRepository extends InMemorySavedModelsRepository {
  RecordingSavedRepository({this.failMembership = false});

  bool failMembership;
  final List<String> saves = [];
  Completer<void>? saveGate;

  @override
  Future<void> saveModel(String userId, String buildId) async {
    saves.add(buildId);
    if (saveGate != null) await saveGate!.future;
    await super.saveModel(userId, buildId);
  }

  @override
  Future<void> setMembership(
    String userId, {
    required String buildId,
    required String collectionId,
    required bool member,
  }) async {
    if (failMembership) {
      throw const SavedModelsException('El servidor no respondió.');
    }
    await super.setMembership(userId,
        buildId: buildId, collectionId: collectionId, member: member);
  }
}

void setPhone(WidgetTester tester, {Size size = const Size(390, 2400)}) {
  tester.view.physicalSize = size;
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);
}

Future<SavedModelsController> pumpDetail(
  WidgetTester tester, {
  required SavedModelsRepository repository,
  CatalogBuild? build,
  Map<String, int>? photoPieces,
  FakeInventoryRepository? inventory,
  String? user = userA,
  Brightness brightness = Brightness.light,
  List<InventoryItem> stock = const [],
  Size size = const Size(390, 2400),
}) async {
  setPhone(tester, size: size);
  inventory ??= FakeInventoryRepository();
  final auth = FakeAuthUserSource(user);
  final controller =
      SavedModelsController(repository: repository, authUserSource: auth)
        ..start();
  addTearDown(controller.dispose);
  final shown = build ?? torre;
  await tester.pumpWidget(MaterialApp(
    theme: buildGraphiteTheme(brightness),
    home: LegoModelDetailPage(
      legoBuild: LegoBuild.fromCatalogBuild(shown),
      photoPieces: photoPieces,
      catalogRepository: InstantCatalog(catalog),
      inventoryRepository: inventory,
      authUserSource: auth,
      savedModels: controller,
      coverImageBuilder: noImage,
      partImageBuilder: noImage,
    ),
  ));
  await tester.pump();
  await answerInventory(tester, inventory, stock);
  return controller;
}

Finder dialogText(String text) =>
    find.descendant(of: find.byType(Dialog), matching: find.text(text));

void main() {
  group('Guardar en colección', () {
    testWidgets(
        'Guardar saves in Todos los guardados and opens the selector at once',
        (tester) async {
      final repository = RecordingSavedRepository();
      final saved = await pumpDetail(tester, repository: repository);

      await tester.tap(find.text('Guardar'));
      await tester.pumpAndSettle();

      expect(repository.saves, [torre.id]);
      expect(saved.isSaved(torre.id), isTrue);
      expect(find.byType(Dialog), findsOneWidget);
      expect(dialogText('Guardar en colección'), findsOneWidget);
      expect(dialogText('Opcional. El modelo ya está en Todos los guardados.'),
          findsOneWidget);
      // No intermediate notice or «Elegir colección» step.
      expect(find.text('Elegir colección'), findsNothing);
      expect(find.byType(BottomSheet), findsNothing);
    });

    testWidgets(
        'closing without a collection keeps the model in Todos los guardados',
        (tester) async {
      final repository = RecordingSavedRepository();
      final saved = await pumpDetail(tester, repository: repository);

      // «Listo».
      await tester.tap(find.text('Guardar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Listo'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);
      expect(saved.isSaved(torre.id), isTrue);
      expect(find.text('Guardado'), findsOneWidget);

      // «Guardado» reopens the selector; tapping outside closes it.
      await tester.tap(find.text('Guardado'));
      await tester.pumpAndSettle();
      expect(dialogText('Guardar en colección'), findsOneWidget);
      await tester.tapAt(const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsNothing);

      // The close button.
      await tester.tap(find.text('Guardado'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Cerrar'));
      await tester.pumpAndSettle();

      expect(saved.isSaved(torre.id), isTrue);
      expect(repository.saves, [torre.id],
          reason: '«Guardado» never saves again nor unsaves');
    });

    testWidgets(
        'several collections can be chosen; Todos los guardados has it once',
        (tester) async {
      final repository = RecordingSavedRepository();
      final a = await repository.createCollection(userA, 'Para el fin');
      final b = await repository.createCollection(userA, 'Regalos');
      final saved = await pumpDetail(tester, repository: repository);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Guardar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Para el fin'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Regalos'));
      await tester.pumpAndSettle();

      expect(saved.snapshot.collectionsOf(torre.id), {a.id, b.id});
      expect(saved.snapshot.savedBuildIds, [torre.id]);

      // Unchecking one keeps the model saved.
      await tester.tap(find.text('Regalos'));
      await tester.pumpAndSettle();
      expect(saved.snapshot.collectionsOf(torre.id), {a.id});
      expect(saved.isSaved(torre.id), isTrue);
    });

    testWidgets('Nueva colección validates, creates and comes back checked',
        (tester) async {
      final repository = RecordingSavedRepository();
      final saved = await pumpDetail(tester, repository: repository);

      await tester.tap(find.text('Guardar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Nueva colección'));
      await tester.pumpAndSettle();
      // Same single dialog, new inner step.
      expect(find.byType(Dialog), findsOneWidget);
      expect(dialogText('Nueva colección'), findsOneWidget);

      await tester.enterText(find.byType(TextField), '   ');
      await tester.tap(find.text('Crear'));
      await tester.pumpAndSettle();
      expect(find.text('Escribe un nombre para la colección.'), findsOneWidget);
      expect(saved.snapshot.collections, isEmpty);

      // «Volver» returns to the selector without creating anything.
      await tester.tap(find.byTooltip('Volver'));
      await tester.pumpAndSettle();
      expect(dialogText('Guardar en colección'), findsOneWidget);

      await tester.tap(find.text('Nueva colección'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '  Favoritos ');
      await tester.tap(find.text('Crear'));
      await tester.pumpAndSettle();

      expect(dialogText('Guardar en colección'), findsOneWidget);
      final created = saved.snapshot.collections.single;
      expect(created.name, 'Favoritos');
      expect(created.buildIds, [torre.id]);
      final tile = tester.widget<CheckboxListTile>(
          find.byKey(ValueKey('collection-option-${created.id}')));
      expect(tile.value, isTrue);
    });

    testWidgets('Nueva colección starts empty after Volver or Cancelar',
        (tester) async {
      await pumpDetail(tester, repository: RecordingSavedRepository());

      await tester.tap(find.text('Guardar'));
      await tester.pumpAndSettle();
      for (final leave in [find.byTooltip('Volver'), find.text('Cancelar')]) {
        await tester.tap(find.text('Nueva colección'));
        await tester.pumpAndSettle();
        await tester.enterText(find.byType(TextField), '   ');
        await tester.tap(find.text('Crear'));
        await tester.pumpAndSettle();
        expect(
            find.text('Escribe un nombre para la colección.'), findsOneWidget);

        await tester.tap(leave);
        await tester.pumpAndSettle();
        expect(dialogText('Guardar en colección'), findsOneWidget);

        await tester.tap(find.text('Nueva colección'));
        await tester.pumpAndSettle();
        final field = tester.widget<TextField>(find.byType(TextField));
        expect(field.controller!.text, isEmpty);
        expect(find.text('Escribe un nombre para la colección.'), findsNothing);
        await tester.tap(find.byTooltip('Volver'));
        await tester.pumpAndSettle();
      }
    });

    testWidgets('Nueva colección fits with the keyboard open at a large scale',
        (tester) async {
      setPhone(tester, size: const Size(360, 640));
      final repository = RecordingSavedRepository();
      final auth = FakeAuthUserSource(userA);
      final controller =
          SavedModelsController(repository: repository, authUserSource: auth)
            ..start();
      addTearDown(controller.dispose);
      final keyboard = ValueNotifier<double>(0);
      addTearDown(keyboard.dispose);
      await tester.pumpWidget(MaterialApp(
        theme: buildGraphiteTheme(Brightness.dark),
        builder: (context, child) => ValueListenableBuilder<double>(
          valueListenable: keyboard,
          builder: (context, inset, _) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: const TextScaler.linear(1.6),
              viewInsets: EdgeInsets.only(bottom: inset),
            ),
            child: child!,
          ),
        ),
        home: LegoModelDetailPage(
          legoBuild: LegoBuild.fromCatalogBuild(torre),
          catalogRepository: InstantCatalog(catalog),
          inventoryRepository: FakeInventoryRepository(),
          authUserSource: auth,
          savedModels: controller,
          coverImageBuilder: noImage,
          partImageBuilder: noImage,
        ),
      ));
      await tester.pump();
      final inventory = tester
          .widget<LegoModelDetailPage>(find.byType(LegoModelDetailPage))
          .inventoryRepository! as FakeInventoryRepository;
      await answerInventory(tester, inventory, const []);
      await controller.save(torre.id);
      await tester.pump();
      await tester.tap(find.text('Guardado'));
      await tester.pumpAndSettle();
      await tester.ensureVisible(find.text('Nueva colección'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Nueva colección'));
      await tester.pumpAndSettle();
      // The keyboard opens for the name field.
      keyboard.value = 300;
      await tester.pumpAndSettle();
      expect(tester.takeException(), isNull);
      expect(find.text('Crear'), findsOneWidget);
      // The dialog's card, not the full-screen area it is laid out in.
      final dialog = tester.getRect(find
          .descendant(of: find.byType(Dialog), matching: find.byType(Material))
          .first);
      expect(dialog.bottom, lessThanOrEqualTo(640 - 300));
      expect(tester.getRect(find.text('Crear')).bottom,
          lessThanOrEqualTo(dialog.bottom));
    });

    testWidgets('Quitar de Guardados confirms when collections are affected',
        (tester) async {
      final repository = RecordingSavedRepository();
      final collection = await repository.createCollection(userA, 'Regalos');
      await repository.saveModel(userA, torre.id);
      await repository.setMembership(userA,
          buildId: torre.id, collectionId: collection.id, member: true);
      final saved = await pumpDetail(tester, repository: repository);
      await tester.pumpAndSettle();
      expect(find.text('Guardado'), findsOneWidget);

      await tester.tap(find.text('Guardado'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Quitar de Guardados'));
      await tester.pumpAndSettle();
      expect(dialogText('También se quitará de 1 colección.'), findsOneWidget);

      await tester.tap(find.text('Cancelar'));
      await tester.pumpAndSettle();
      expect(saved.isSaved(torre.id), isTrue);

      await tester.tap(find.text('Quitar de Guardados'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Quitar'));
      await tester.pumpAndSettle();

      expect(find.byType(Dialog), findsNothing);
      expect(saved.isSaved(torre.id), isFalse);
      // Its memberships go too; the collection itself stays.
      expect(saved.snapshot.collections.single.buildIds, isEmpty);
      expect(find.text('Guardar'), findsOneWidget);
    });

    testWidgets('an organising error keeps the save and is reported',
        (tester) async {
      final repository = RecordingSavedRepository(failMembership: true);
      await repository.createCollection(userA, 'Regalos');
      final saved = await pumpDetail(tester, repository: repository);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Guardar'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Regalos'));
      await tester.pumpAndSettle();

      expect(find.textContaining('El servidor no respondió.'), findsOneWidget);
      expect(saved.isSaved(torre.id), isTrue);
      expect(dialogText('Opcional. El modelo ya está en Todos los guardados.'),
          findsOneWidget);
    });

    testWidgets('a double tap saves once', (tester) async {
      final repository = RecordingSavedRepository()..saveGate = Completer();
      await pumpDetail(tester, repository: repository);

      await tester.tap(find.text('Guardar'));
      await tester.pump();
      await tester.tap(find.byKey(const ValueKey('save-model')),
          warnIfMissed: false);
      await tester.pump();
      repository.saveGate!.complete();
      await tester.pumpAndSettle();

      expect(repository.saves, [torre.id]);
      expect(find.byType(Dialog), findsOneWidget);
    });

    testWidgets('without a backend nothing is shown as saved', (tester) async {
      await pumpDetail(tester,
          repository: const UnconnectedSavedModelsRepository());
      await tester.pumpAndSettle();

      await tester.tap(find.text('Guardar'));
      await tester.pumpAndSettle();

      expect(find.byType(Dialog), findsNothing);
      expect(find.text(const SavedModelsUnavailableException().message),
          findsOneWidget);
      expect(find.text('Guardado'), findsNothing);
      expect(find.text('Opcional. El modelo ya está en Todos los guardados.'),
          findsNothing);
    });
  });

  group('Model detail', () {
    testWidgets('with the inventory: every part, stock beyond need, missing',
        (tester) async {
      final inventory = FakeInventoryRepository();
      await pumpDetail(tester,
          repository: InMemorySavedModelsRepository(),
          inventory: inventory,
          stock: [held('3001', 9)]);

      expect(find.text('Con tu inventario'), findsOneWidget);
      expect(find.text('Con las piezas de esta foto'), findsNothing);
      // 3001: 2 of 2 covered (9 held), 3003: 0 of 4 → 2 of 6.
      expect(find.text('33% · 2 de 6 piezas'), findsOneWidget);
      expect(find.text('Brick 2 × 4'), findsOneWidget);
      expect(find.text('Ref. 3001'), findsOneWidget);
      expect(find.text('Tienes 9'), findsOneWidget);
      expect(find.text('Brick 2 × 2'), findsOneWidget);
      expect(find.text('Necesita 4'), findsOneWidget);
      expect(find.text('Faltan 4'), findsOneWidget);
      expect(find.text('Ver instrucciones'), findsOneWidget);
      expect(find.text('Descripción de Torre'), findsOneWidget);
      expect(find.text('6 piezas'), findsOneWidget);
    });

    testWidgets('from a quick scan: only the photo, never the inventory',
        (tester) async {
      final inventory = FakeInventoryRepository();
      await pumpDetail(tester,
          repository: InMemorySavedModelsRepository(),
          inventory: inventory,
          photoPieces: const {'3001': 2, '3003': 1});
      await tester.pumpAndSettle();

      expect(inventory.calls, isEmpty);
      expect(find.text('Con las piezas de esta foto'), findsOneWidget);
      expect(find.text('Con tu inventario'), findsNothing);
      expect(find.text('50% · 3 de 6 piezas'), findsOneWidget);
      expect(find.text('En la foto 2'), findsOneWidget);
      expect(find.text('En la foto 1'), findsOneWidget);
      expect(find.text('Faltan 3'), findsOneWidget);
    });

    testWidgets('signed out: no coverage invented, requirements listed',
        (tester) async {
      final inventory = FakeInventoryRepository();
      await pumpDetail(tester,
          repository: InMemorySavedModelsRepository(),
          inventory: inventory,
          user: null);
      await tester.pumpAndSettle();

      expect(inventory.calls, isEmpty);
      expect(
          find.text(
              'Inicia sesión para comparar este modelo con tu inventario.'),
          findsOneWidget);
      expect(find.textContaining('%'), findsNothing);
      expect(find.text('Necesita 2'), findsOneWidget);
      expect(find.text('Necesita 4'), findsOneWidget);
      expect(find.textContaining('Faltan'), findsNothing);
      expect(find.textContaining('Tienes'), findsNothing);
    });

    testWidgets('a model without BOM says so instead of 0% or 100%',
        (tester) async {
      final inventory = FakeInventoryRepository();
      await pumpDetail(tester,
          repository: InMemorySavedModelsRepository(),
          inventory: inventory,
          build: banco,
          stock: [held('3001', 9)]);

      expect(find.text('Sin información de piezas'), findsOneWidget);
      expect(find.textContaining('%'), findsNothing);
      expect(
          find.text('No hay información de piezas disponible'), findsOneWidget);
    });

    testWidgets('dark theme renders without overflow at 360 dp',
        (tester) async {
      final inventory = FakeInventoryRepository();
      await pumpDetail(tester,
          repository: InMemorySavedModelsRepository(),
          inventory: inventory,
          brightness: Brightness.dark,
          size: const Size(360, 2000),
          stock: [held('3001', 1)]);
      expect(tester.takeException(), isNull);
      final context = tester.element(find.text('Con tu inventario'));
      expect(Theme.of(context).brightness, Brightness.dark);
      expect(Theme.of(context).scaffoldBackgroundColor,
          GraphiteColors.dark.background);
    });
  });

  group('Action dialogs', () {
    Future<List<ImageSource>> pumpLauncher(
      WidgetTester tester,
      Future<void> Function(BuildContext context, PhotoPicker picker) open, {
      String? user = userA,
    }) async {
      setPhone(tester);
      final picked = <ImageSource>[];
      Future<String?> picker(ImageSource source) async {
        picked.add(source);
        return null; // Cancelled in the native picker.
      }

      await tester.pumpWidget(MaterialApp(
        theme: buildGraphiteTheme(Brightness.light),
        routes: {'/login': (context) => const Scaffold(body: Text('login'))},
        home: Builder(
          builder: (context) => Scaffold(
            body: Center(
              child: TextButton(
                onPressed: () => open(context, picker),
                child: const Text('abrir'),
              ),
            ),
          ),
        ),
      ));
      await tester.tap(find.text('abrir'));
      await tester.pumpAndSettle();
      return picked;
    }

    testWidgets('Agregar piezas: four options in order, sorter disabled',
        (tester) async {
      final inventory = FakeInventoryRepository();
      final picked = await pumpLauncher(
        tester,
        (context, picker) => startAddPieces(context,
            inventoryRepository: inventory,
            authUserSource: FakeAuthUserSource(userA),
            partImageBuilder: noImage,
            picker: picker),
      );

      expect(find.byType(Dialog), findsOneWidget);
      expect(find.byType(BottomSheet), findsNothing);
      final labels = [
        'Cámara',
        'Galería',
        'Registro manual',
        'Usar clasificador físico'
      ];
      final ys =
          labels.map((l) => tester.getTopLeft(dialogText(l)).dy).toList();
      expect(ys, orderedEquals([...ys]..sort()));
      expect(dialogText('Futuro'), findsOneWidget);

      // The sorter has no action: the dialog stays open, nothing happens.
      await tester.tap(dialogText('Usar clasificador físico'));
      await tester.pumpAndSettle();
      expect(find.byType(Dialog), findsOneWidget);
      expect(picked, isEmpty);

      await tester.tap(dialogText('Galería'));
      await tester.pumpAndSettle();
      expect(picked, [ImageSource.gallery]);
      expect(find.byType(Dialog), findsNothing);
    });

    testWidgets('Agregar piezas: Registro manual opens the adjustment',
        (tester) async {
      await pumpLauncher(
        tester,
        (context, picker) => startAddPieces(context,
            inventoryRepository: FakeInventoryRepository(),
            authUserSource: FakeAuthUserSource(userA),
            partImageBuilder: noImage,
            picker: picker),
      );
      await tester.tap(dialogText('Registro manual'));
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AppBar, 'Ajustar inventario'), findsOneWidget);
    });

    testWidgets('Agregar piezas without a session asks to sign in',
        (tester) async {
      final picked = await pumpLauncher(
        tester,
        (context, picker) => startAddPieces(context,
            inventoryRepository: FakeInventoryRepository(),
            authUserSource: FakeAuthUserSource(null),
            partImageBuilder: noImage,
            picker: picker),
      );
      await tester.tap(dialogText('Cámara'));
      await tester.pumpAndSettle();
      expect(picked, isEmpty);
      expect(find.text('login'), findsOneWidget);
    });

    testWidgets('Escaneo rápido: Cámara and Galería, inventory untouched',
        (tester) async {
      final picked = await pumpLauncher(
        tester,
        (context, picker) => startQuickScan(context,
            picker: picker, catalogRepository: InstantCatalog(catalog)),
      );
      expect(dialogText('Escaneo rápido'), findsOneWidget);
      expect(find.textContaining('Tu inventario no cambia'), findsOneWidget);
      expect(dialogText('Cámara'), findsOneWidget);
      expect(dialogText('Galería'), findsOneWidget);
      expect(dialogText('Registro manual'), findsNothing);

      await tester.tap(dialogText('Cámara'));
      await tester.pumpAndSettle();
      expect(picked, [ImageSource.camera]);
    });
  });

  group('Two kinds of scan', () {
    Future<String> writePhoto(WidgetTester tester) async {
      late String path;
      await tester.runAsync(() async {
        final dir = await Directory.systemTemp.createTemp('aedifica-photo');
        addTearDown(() => dir.delete(recursive: true));
        final file = File('${dir.path}/photo.png');
        await file.writeAsBytes(img.encodePng(img.Image(width: 8, height: 8)));
        path = file.path;
      });
      return path;
    }

    Future<void> launch(
      WidgetTester tester,
      Future<void> Function(BuildContext context) open,
    ) async {
      setPhone(tester);
      await tester.pumpWidget(MaterialApp(
        theme: buildGraphiteTheme(Brightness.light),
        home: Builder(
          builder: (context) => Scaffold(
            body: TextButton(
                onPressed: () => open(context), child: const Text('abrir')),
          ),
        ),
      ));
      await tester.tap(find.text('abrir'));
      await tester.pumpAndSettle();
    }

    testWidgets('Escaneo rápido is temporary and never reads the inventory',
        (tester) async {
      final path = await writePhoto(tester);
      final inventory = FakeInventoryRepository();
      await launch(
          tester,
          (context) => startQuickScan(context,
              picker: (_) async => path,
              catalogRepository: InstantCatalog(catalog),
              authUserSource: FakeAuthUserSource(userA)));
      await tester.tap(dialogText('Galería'));
      await tester.pumpAndSettle();

      final page = tester.widget<PhotoScanPage>(find.byType(PhotoScanPage));
      expect(page.purpose, PhotoScanPurpose.quickScan);
      expect(page.source, 'gallery');
      expect(find.widgetWithText(AppBar, 'Escaneo rápido'), findsOneWidget);
      expect(find.textContaining('Tu inventario no cambia.'), findsOneWidget);
      expect(find.text('Buscar construcciones'), findsOneWidget);
      expect(inventory.calls, isEmpty);
    });

    testWidgets('Agregar piezas with a photo leads to the explicit review',
        (tester) async {
      final path = await writePhoto(tester);
      final inventory = FakeInventoryRepository();
      await launch(
          tester,
          (context) => startAddPieces(context,
              inventoryRepository: inventory,
              authUserSource: FakeAuthUserSource(userA),
              partImageBuilder: noImage,
              picker: (_) async => path));
      await tester.tap(dialogText('Cámara'));
      await tester.pumpAndSettle();

      final page = tester.widget<PhotoScanPage>(find.byType(PhotoScanPage));
      expect(page.purpose, PhotoScanPurpose.addToInventory);
      expect(page.source, 'camera');
      expect(find.widgetWithText(AppBar, 'Agregar piezas'), findsOneWidget);
      expect(find.textContaining('revisar cada una antes de agregarla'),
          findsOneWidget);
      expect(find.text('Analizar piezas'), findsOneWidget);
      // Nothing is written by opening it.
      expect(inventory.adjustments, isEmpty);
    });
  });

  group('Inicio', () {
    Future<(FakeInventoryRepository, List<(AppTab, BuildSection?)>)> pumpHome(
      WidgetTester tester, {
      List<ScanRecord> pending = const [],
      String? user = userA,
      String? name = 'Ana María López',
    }) async {
      setPhone(tester, size: const Size(360, 2400));
      final inventory = FakeInventoryRepository();
      final scans = FakeScanRepository();
      for (final scan in pending) {
        scans.stored[scan.id] = scan;
      }
      final visits = <(AppTab, BuildSection?)>[];
      final selected = ValueNotifier(AppTab.home);
      final section = ValueNotifier(BuildSection.explore);
      addTearDown(selected.dispose);
      addTearDown(section.dispose);
      await tester.pumpWidget(MaterialApp(
        theme: buildGraphiteTheme(Brightness.light),
        home: AppShellScope(
          selectedTab: selected,
          buildSection: section,
          goTo: (tab, {section}) async => visits.add((tab, section)),
          child: HomePage(
            catalogRepository: InstantCatalog(catalog),
            inventoryRepository: inventory,
            scanRepository: scans,
            authUserSource: FakeAuthUserSource(user),
            coverImageBuilder: noImage,
            partImageBuilder: noImage,
            userNameOf: () => name,
          ),
        ),
      ));
      await tester.pump();
      return (inventory, visits);
    }

    ScanRecord pendingScan(String id) => ScanRecord(
          id: id,
          source: 'camera',
          status: 'pending_review',
          createdAt: DateTime(2026, 11, 3),
          detectionCount: 1,
        );

    testWidgets('blocks in order, real summary, recommendations first',
        (tester) async {
      final (inventory, visits) =
          await pumpHome(tester, pending: [pendingScan('s1')]);
      await answerInventory(tester, inventory, [
        held('3001', 6),
        held('3003', 2),
        held('3010', 1),
        held('3020', 1),
        held('3040', 0),
      ]);

      double top(String key) => tester.getTopLeft(find.byKey(ValueKey(key))).dy;
      expect(top('home-quick-scan'), lessThan(top('home-add-pieces')));
      expect(top('home-add-pieces'), top('home-inventory'),
          reason: 'side by side');
      expect(top('home-inventory'), lessThan(top('home-recommendations')));
      expect(top('home-recommendations'), lessThan(top('home-pending-scans')));

      expect(
          find.text('Toma una foto y mira qué puedes armar'), findsOneWidget);
      // 10 units of 4 types in stock (a zero row is not a type in stock).
      expect(find.text('10 piezas · 4 tipos'), findsOneWidget);
      // Up to two models: Torre 4/6 (66%) above Puente 6/10 (60%).
      expect(find.byKey(const ValueKey('home-recommendation-b-torre')),
          findsOneWidget);
      expect(find.byKey(const ValueKey('home-recommendation-b-puente')),
          findsOneWidget);
      expect(find.text('66% · 4 de 6 piezas'), findsOneWidget);
      expect(find.text('1 escaneo por revisar'), findsOneWidget);
      expect(tester.takeException(), isNull);

      await tester.tap(find.text('Ver más'));
      expect(visits.last, (AppTab.build, BuildSection.withMyPieces));
      await tester.tap(find.text('Inventario'));
      expect(visits.last, (AppTab.inventory, null));
    });

    testWidgets('no pending scans: no strip; an empty inventory says so',
        (tester) async {
      final (inventory, _) = await pumpHome(tester);
      await answerInventory(tester, inventory, const []);
      expect(find.byKey(const ValueKey('home-pending-scans')), findsNothing);
      expect(find.text('Aún no tienes piezas'), findsOneWidget);
      expect(
          find.text('Agrega piezas a tu inventario para ver qué puedes armar.'),
          findsOneWidget);
    });

    testWidgets('signed out: useful states, nothing personal invented',
        (tester) async {
      final (signedOut, _) = await pumpHome(tester, user: null);
      await tester.pumpAndSettle();
      expect(signedOut.calls, isEmpty);
      expect(find.text('Inicio'), findsOneWidget);
      expect(find.textContaining('Hola'), findsNothing);
      expect(find.text('Inicia sesión para ver tus piezas'), findsOneWidget);
      expect(
          find.text(
              'Inicia sesión para ver qué puedes armar con tu inventario.'),
          findsOneWidget);
      expect(find.textContaining('%'), findsNothing);
    });
  });

  testWidgets('Inicio: a session without a name on record says «Hola»',
      (tester) async {
    setPhone(tester);
    final selected = ValueNotifier(AppTab.home);
    final section = ValueNotifier(BuildSection.explore);
    addTearDown(selected.dispose);
    addTearDown(section.dispose);
    await tester.pumpWidget(MaterialApp(
      home: AppShellScope(
        selectedTab: selected,
        buildSection: section,
        goTo: (tab, {section}) async {},
        child: HomePage(
          catalogRepository: InstantCatalog(catalog),
          inventoryRepository: FakeInventoryRepository(),
          scanRepository: FakeScanRepository(),
          authUserSource: FakeAuthUserSource(userA),
          coverImageBuilder: noImage,
          userNameOf: () => '   ',
        ),
      ),
    ));
    await tester.pump();
    expect(find.text('Hola'), findsOneWidget);
    expect(find.text('Inicio'), findsNothing);
  });

  test('firstName keeps only the first word, never invents one', () {
    expect(firstName('  Julio Del Valle '), 'Julio');
    expect(firstName('Ana'), 'Ana');
    expect(firstName(''), isNull);
    expect(firstName('   '), isNull);
    expect(firstName(null), isNull);
  });

  group('Guardados', () {
    Future<SavedModelsController> pumpSaved(
      WidgetTester tester,
      SavedModelsRepository repository,
    ) async {
      setPhone(tester);
      final auth = FakeAuthUserSource(userA);
      final controller =
          SavedModelsController(repository: repository, authUserSource: auth)
            ..start();
      addTearDown(controller.dispose);
      await tester.pumpWidget(MaterialApp(
        theme: buildGraphiteTheme(Brightness.light),
        home: Scaffold(
          body: SavedView(
            catalogRepository: InstantCatalog(catalog),
            inventoryRepository: FakeInventoryRepository(),
            authUserSource: auth,
            savedModels: controller,
            coverImageBuilder: noImage,
          ),
        ),
      ));
      await tester.pumpAndSettle();
      return controller;
    }

    testWidgets(
        'Todos los guardados first, then collections; no general create button',
        (tester) async {
      final repository = InMemorySavedModelsRepository();
      await repository.saveModel(userA, torre.id);
      await repository.saveModel(userA, puente.id);
      final c = await repository.createCollection(userA, 'Regalos');
      await repository.setMembership(userA,
          buildId: torre.id, collectionId: c.id, member: true);
      await pumpSaved(tester, repository);

      final all = tester.getTopLeft(find.byKey(const ValueKey('saved-all')));
      final regalos =
          tester.getTopLeft(find.byKey(ValueKey('saved-collection-${c.id}')));
      expect(all.dy <= regalos.dy && all.dx < regalos.dx, isTrue);
      expect(find.text('Todos los guardados'), findsOneWidget);
      expect(find.text('2 modelos'), findsOneWidget);
      expect(find.text('1 modelo'), findsOneWidget);
      expect(find.text('Nueva colección'), findsNothing);
      expect(find.byIcon(Icons.add), findsNothing);
    });

    testWidgets('deleting a collection keeps its models in Todos los guardados',
        (tester) async {
      final repository = InMemorySavedModelsRepository();
      await repository.saveModel(userA, torre.id);
      final c = await repository.createCollection(userA, 'Regalos');
      await repository.setMembership(userA,
          buildId: torre.id, collectionId: c.id, member: true);
      final controller = await pumpSaved(tester, repository);

      await tester.tap(find.text('Regalos'));
      await tester.pumpAndSettle();
      await tester.tap(find.byTooltip('Eliminar colección'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Sus modelos seguirán en Todos los guardados'),
          findsOneWidget);
      await tester.tap(find.text('Eliminar'));
      await tester.pumpAndSettle();

      expect(controller.snapshot.collections, isEmpty);
      expect(controller.snapshot.savedBuildIds, [torre.id]);
      expect(find.text('Todos los guardados'), findsOneWidget);
    });

    testWidgets('unconnected backend: explained, never presented as saved',
        (tester) async {
      await pumpSaved(tester, const UnconnectedSavedModelsRepository());
      expect(find.text('Guardados todavía no está conectado'), findsOneWidget);
      expect(find.text('Todos los guardados'), findsNothing);
    });

    test(
        'the default repository is the account in Supabase unless the demo '
        'is enabled', () {
      // Building it does not touch Supabase (not initialized in tests).
      final repository = SavedModelsRepository.fromEnvironment();
      expect(repository, isA<SupabaseSavedModelsRepository>());
      expect(repository.isPersistent, isTrue);
      expect(repository.isDemo, isFalse);
      final demo = InMemorySavedModelsRepository(demo: true);
      expect(demo.isPersistent, isFalse);
      expect(demo.isDemo, isTrue);
    });
  });

  group('Appearance', () {
    testWidgets('Perfil switches Sistema / Claro / Oscuro and stores it',
        (tester) async {
      setPhone(tester);
      final store = _MemoryAppearanceStore();
      final appearance = AppearanceController(store: store);
      addTearDown(appearance.dispose);
      final auth = FakeAuthUserSource(null);
      await tester.pumpWidget(AppearanceScope(
        controller: appearance,
        child: ValueListenableBuilder<ThemeMode>(
          valueListenable: appearance,
          builder: (context, mode, _) => MaterialApp(
            theme: buildGraphiteTheme(Brightness.light),
            darkTheme: buildGraphiteTheme(Brightness.dark),
            themeMode: mode,
            home: ProfilePage(authUserSource: auth, emailOf: () => null),
          ),
        ),
      ));
      await tester.pumpAndSettle();
      expect(find.text('Sistema'), findsOneWidget);
      expect(find.text('Iniciar sesión'), findsOneWidget);
      // No controls that do nothing.
      expect(find.text('Toca para editar'), findsNothing);
      expect(find.text('Detalles de cuenta'), findsNothing);

      await tester.tap(find.text('Oscuro'));
      await tester.pumpAndSettle();
      expect(appearance.value, ThemeMode.dark);
      expect(store.saved, ThemeMode.dark);
      final context = tester.element(find.text('Perfil'));
      expect(Theme.of(context).brightness, Brightness.dark);

      // Signing in or out does not change it.
      auth.emit(userA);
      await tester.pumpAndSettle();
      expect(appearance.value, ThemeMode.dark);
      expect(find.text('Cerrar sesión'), findsOneWidget);
    });

    test('a stored choice is restored; failures keep the system default',
        () async {
      final restored = AppearanceController(
          store: _MemoryAppearanceStore()..saved = ThemeMode.light);
      await restored.load();
      expect(restored.value, ThemeMode.light);

      final broken = AppearanceController(store: _BrokenAppearanceStore());
      await broken.load();
      expect(broken.value, ThemeMode.system);
      await broken.select(ThemeMode.dark);
      expect(broken.value, ThemeMode.dark);
    });
  });

  test('part names read as dimensions, never invented', () {
    expect(partDisplayName('Brick 2 x 4', '3001'), 'Brick 2 × 4');
    expect(partDisplayName('Slope 2x1', '3040'), 'Slope 2 × 1');
    expect(partDisplayName('', '3004'), 'Pieza 3004');
    expect(partDisplayName(null, '3004'), 'Pieza 3004');
  });

  test('the bottom bar has exactly four tabs in the agreed order', () {
    final items = PersistentBottomBarScaffold().items;
    expect([for (final i in items) i.title],
        ['Inicio', 'Construir', 'Inventario', 'Perfil']);
    expect(debugDefaultTargetPlatformOverride, isNull);
  });
}

class _MemoryAppearanceStore implements AppearanceStore {
  ThemeMode? saved;

  @override
  Future<ThemeMode?> load() async => saved;

  @override
  Future<void> save(ThemeMode mode) async => saved = mode;
}

class _BrokenAppearanceStore implements AppearanceStore {
  @override
  Future<ThemeMode?> load() => throw StateError('no prefs');

  @override
  Future<void> save(ThemeMode mode) => throw StateError('no prefs');
}
