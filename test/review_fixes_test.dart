// Regression tests for the review of the Grafito redesign (R1–R5 of
// Aedifica_Revision_UI_acf66cf.md). They run the real shell, the real
// pages and controlled Futures; nothing touches Supabase or the network.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:camera_test_app/config/appearance_controller.dart';
import 'package:camera_test_app/data/build_theme_repository.dart';
import 'package:camera_test_app/data/detector_prediction.dart';
import 'package:camera_test_app/data/inventory_repository.dart';
import 'package:camera_test_app/data/saved_models_repository.dart';
import 'package:camera_test_app/ui/bottom_navbar.dart';
import 'package:camera_test_app/ui/build/build_page.dart';
import 'package:camera_test_app/ui/build/saved_view.dart';
import 'package:camera_test_app/ui/home/photo_flows.dart';
import 'package:camera_test_app/ui/inventory/inventory_page.dart';
import 'package:camera_test_app/ui/legoModelDetail/lego_model_detail_page.dart';
import 'package:camera_test_app/ui/models/lego_build_model.dart';
import 'package:camera_test_app/ui/profile/profile_page.dart';
import 'package:camera_test_app/ui/saved/save_to_collection_dialog.dart';
import 'package:camera_test_app/ui/saved/saved_models_controller.dart';
import 'package:camera_test_app/ui/scan/photo_scan_page.dart';
import 'package:camera_test_app/ui/scan/scan_review_page.dart';
import 'package:camera_test_app/ui/theme/graphite_theme.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:image/image.dart' as img;

import 'support/inventory_fakes.dart';
import 'support/scan_fakes.dart';
import 'ui_graphite_test.dart'
    show
        InstantCatalog,
        RecordingSavedRepository,
        answerInventory,
        catalog,
        dialogText,
        noImage,
        setPhone,
        torre;

const userA = 'u1';
const userB = 'u2';

class NoThemes implements BuildThemeRepository {
  @override
  bool get isProvisional => true;

  @override
  Future<List<BuildTheme>> listThemes() async => const [];
}

class _MemoryAppearanceStore implements AppearanceStore {
  ThemeMode? saved;

  @override
  Future<ThemeMode?> load() async => saved;

  @override
  Future<void> save(ThemeMode mode) async => saved = mode;
}

/// Writes wait on gates; reads can be made to fail.
class GatedSavedRepository extends RecordingSavedRepository {
  Completer<void>? createGate;
  Completer<void>? loadGate;
  bool failLoads = false;
  bool failSaves = false;
  int loads = 0;
  final List<(String, String, bool)> memberships = [];

  @override
  Future<SavedModelsSnapshot> load(String userId) async {
    loads++;
    if (loadGate != null) await loadGate!.future;
    if (failLoads) throw const SocketException('sin red');
    return super.load(userId);
  }

  @override
  Future<void> saveModel(String userId, String buildId) async {
    if (failSaves) {
      saves.add(buildId);
      throw const SavedModelsException('El servidor rechazó el guardado.');
    }
    await super.saveModel(userId, buildId);
  }

  @override
  Future<SavedCollection> createCollection(String userId, String name) async {
    if (createGate != null) await createGate!.future;
    return super.createCollection(userId, name);
  }

  @override
  Future<void> setMembership(
    String userId, {
    required String buildId,
    required String collectionId,
    required bool member,
  }) {
    memberships.add((userId, collectionId, member));
    return super.setMembership(userId,
        buildId: buildId, collectionId: collectionId, member: member);
  }
}

/// Bounded pumping, for screens showing a real photo (decoded outside the
/// fake clock, so pumpAndSettle would never settle).
Future<void> settle(WidgetTester tester, {int frames = 8}) async {
  for (var i = 0; i < frames; i++) {
    await tester.pump(const Duration(milliseconds: 100));
  }
}

Finder navLabel(String label) =>
    find.descendant(of: find.byType(NavigationBar), matching: find.text(label));

late FakeInventoryRepository detailInventory;

/// A detail page with its inventory answered at once.
Future<SavedModelsController> pumpDetailWith(
  WidgetTester tester,
  SavedModelsRepository repository,
  FakeAuthUserSource auth,
) async {
  setPhone(tester);
  final controller =
      SavedModelsController(repository: repository, authUserSource: auth)
        ..start();
  addTearDown(controller.dispose);
  final inventory = detailInventory = FakeInventoryRepository();
  await tester.pumpWidget(MaterialApp(
    theme: buildGraphiteTheme(Brightness.light),
    home: LegoModelDetailPage(
      legoBuild: LegoBuild.fromCatalogBuild(torre),
      catalogRepository: InstantCatalog(catalog),
      inventoryRepository: inventory,
      authUserSource: auth,
      savedModels: controller,
      coverImageBuilder: noImage,
      partImageBuilder: noImage,
    ),
  ));
  await tester.pump();
  await answerInventory(tester, inventory, const []);
  return controller;
}

void main() {
  group('R1 · Agregar piezas returns only after the review', () {
    late String photoPath;
    late Map<String, Object?> detectorAnswer;

    setUpAll(() async {
      final dir = await Directory.systemTemp.createTemp('aedifica-r1');
      final file = File('${dir.path}/photo.png');
      await file.writeAsBytes(img.encodePng(img.Image(width: 8, height: 8)));
      photoPath = file.path;
      // A real aedifica/13 answer (one 3003) with only its served alias
      // replaced by aedifica/14's, which keeps the same taxonomy.
      detectorAnswer = jsonDecode(
          File('test/fixtures/roboflow_aedifica13/IMG_0885_3003.json')
              .readAsStringSync()) as Map<String, Object?>;
      (detectorAnswer['resolved_model'] as Map)['model_id'] =
          servedDetectorModelId;
    });

    Future<(FakeInventoryRepository, FakeScanRepository)> openAnalysis(
        WidgetTester tester) async {
      setPhone(tester, size: const Size(900, 2400));
      final inventory = FakeInventoryRepository();
      final scans = FakeScanRepository();
      final auth = FakeAuthUserSource(userA);
      await tester.pumpWidget(MaterialApp(
        theme: buildGraphiteTheme(Brightness.light),
        home: InventoryPage(
          repository: inventory,
          authUserSource: auth,
          partImageBuilder: noImage,
          scanRepository: scans,
          picker: (_) async => photoPath,
          photoScanDependencies: PhotoScanDependencies(
            detector: (_) async => detectorAnswer,
            scanRepository: scans,
            imageSizeResolver: (_) async => const Size(3024, 4032),
          ),
        ),
      ));
      await tester.pump();
      await answerInventory(tester, inventory, const []);
      expect(find.text('Mi inventario'), findsOneWidget);
      expect(inventory.calls, [userA]);

      await tester.tap(find.byTooltip('Agregar piezas'));
      await tester.pumpAndSettle();
      await tester.tap(dialogText('Galería'));
      await tester.pumpAndSettle();
      expect(find.byType(PhotoScanPage), findsOneWidget);

      // The photo is read from disk for real.
      await tester.tap(find.text('Analizar piezas'));
      for (var i = 0; i < 10; i++) {
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 100)));
        await tester.pump(const Duration(milliseconds: 100));
      }
      await settle(tester);
      expect(find.byType(ScanReviewPage), findsOneWidget);
      return (inventory, scans);
    }

    testWidgets('analysis → review → confirm → back re-reads Inventario',
        (tester) async {
      final (inventory, scans) = await openAnalysis(tester);
      expect(scans.createCalls, hasLength(1));

      // Reviewing takes its time: the origin has not been resumed.
      await settle(tester, frames: 20);
      expect(inventory.calls, [userA],
          reason: 'no refresh while the review is still open');

      await tester.tap(find.widgetWithText(TextButton, 'Aceptar'));
      await settle(tester);
      await tester
          .tap(find.widgetWithText(ElevatedButton, 'Agregar al inventario'));
      await settle(tester);
      await tester.tap(find.widgetWithText(ElevatedButton, 'Confirmar'));
      await settle(tester);
      expect(scans.confirmCalls, hasLength(1));
      expect(scans.inventory, {'3003': 1});
      expect(inventory.calls, [userA], reason: 'still in the review');

      await tester.pageBack();
      await settle(tester);
      // Back at the origin, not at the analysis screen, which is not
      // reopened, and the inventory is read again.
      expect(find.byType(ScanReviewPage), findsNothing);
      expect(find.byType(PhotoScanPage), findsNothing);
      expect(inventory.calls, [userA, userA]);
      await answerInventory(tester, inventory, [
        const InventoryItem(
            partNumber: '3003',
            quantity: 1,
            name: 'Brick 2 x 2',
            imagePath: null),
      ]);
      expect(find.text('Brick 2 × 2'), findsOneWidget);
      expect(find.text('×1'), findsOneWidget);
    });

    testWidgets('leaving the review without confirming also returns',
        (tester) async {
      final (inventory, scans) = await openAnalysis(tester);

      await tester.pageBack();
      await settle(tester);

      expect(scans.confirmCalls, isEmpty);
      expect(find.byType(PhotoScanPage), findsNothing);
      expect(find.text('Mi inventario'), findsOneWidget);
      expect(inventory.calls, [userA, userA]);
      await answerInventory(tester, inventory, const []);
    });
  });

  group('R2 · appearance keeps the tabs', () {
    testWidgets('a route and its input survive a theme change in Perfil',
        (tester) async {
      setPhone(tester, size: const Size(390, 900));
      final appearance = AppearanceController(store: _MemoryAppearanceStore());
      addTearDown(appearance.dispose);
      final auth = FakeAuthUserSource(null);

      await tester.pumpWidget(AppearanceScope(
        controller: appearance,
        child: ValueListenableBuilder<ThemeMode>(
          valueListenable: appearance,
          // A new shell widget on every rebuild, as MyApp does.
          builder: (context, mode, _) => MaterialApp(
            theme: buildGraphiteTheme(Brightness.light),
            darkTheme: buildGraphiteTheme(Brightness.dark),
            themeMode: mode,
            home: PersistentBottomBarScaffold(
              authUserSource: auth,
              savedModelsRepository: InMemorySavedModelsRepository(),
              tabs: [
                const _OpensDraft(),
                const SizedBox(),
                const SizedBox(),
                ProfilePage(authUserSource: auth, emailOf: () => null),
              ],
            ),
          ),
        ),
      ));
      await tester.tap(find.text('abrir borrador'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'mi borrador');
      final routeState = tester.state(find.byType(_Draft));

      await tester.tap(navLabel('Perfil'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Oscuro'));
      await tester.pumpAndSettle();
      expect(appearance.value, ThemeMode.dark);

      await tester.tap(navLabel('Inicio'));
      await tester.pumpAndSettle();
      expect(find.text('mi borrador'), findsOneWidget);
      expect(tester.state(find.byType(_Draft)), same(routeState),
          reason: 'same route, same state');
      expect(Theme.of(tester.element(find.byType(_Draft))).brightness,
          Brightness.dark);
    });
  });

  group('R3 · Ver más shows Con mis piezas', () {
    Future<FakeInventoryRepository> pumpShell(
      WidgetTester tester, {
      Widget? buildTab,
    }) async {
      setPhone(tester, size: const Size(390, 1600));
      final auth = FakeAuthUserSource(userA);
      final inventory = FakeInventoryRepository();
      await tester.pumpWidget(MaterialApp(
        theme: buildGraphiteTheme(Brightness.light),
        home: PersistentBottomBarScaffold(
          authUserSource: auth,
          savedModelsRepository: InMemorySavedModelsRepository(),
          tabs: [
            const _SeeMore(),
            buildTab ??
                BuildPage(
                  catalogRepository: InstantCatalog(catalog),
                  inventoryRepository: inventory,
                  authUserSource: auth,
                  themeRepository: NoThemes(),
                  coverImageBuilder: noImage,
                  partImageBuilder: noImage,
                ),
            const SizedBox(),
            const SizedBox(),
          ],
        ),
      ));
      await tester.pumpAndSettle();
      return inventory;
    }

    testWidgets('even with a model detail open in Construir', (tester) async {
      final inventory = await pumpShell(tester);
      await tester.tap(navLabel('Construir'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Torre'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      await answerInventory(tester, inventory, const []);
      expect(find.text('Con tu inventario'), findsOneWidget);

      await tester.tap(navLabel('Inicio'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ver más'));
      // The pop, then the tab animation; «Con mis piezas» starts after it.
      for (var i = 0; i < 4; i++) {
        await tester.pump(const Duration(milliseconds: 400));
      }
      await answerInventory(tester, inventory, const []);

      expect(find.text('Con tu inventario'), findsNothing,
          reason: 'the old detail is gone');
      expect(find.text('Sin cobertura (2)'), findsOneWidget);
      expect(find.text('Tu inventario está vacío.'), findsOneWidget);
    });

    testWidgets('a route that refuses to leave is respected', (tester) async {
      await pumpShell(tester, buildTab: const _OpensLocked());
      await tester.tap(navLabel('Construir'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('abrir bloqueada'));
      await tester.pumpAndSettle();

      await tester.tap(navLabel('Inicio'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('ver más'));
      await tester.pumpAndSettle();

      expect(find.text('ajuste en curso'), findsOneWidget);
    });
  });

  group('R4 · writes of an ended session', () {
    testWidgets('A → B while saving: no selector, nothing chained',
        (tester) async {
      final repository = RecordingSavedRepository()..saveGate = Completer();
      final auth = FakeAuthUserSource(userA);
      final controller = await pumpDetailWith(tester, repository, auth);

      await tester.tap(find.text('Guardar'));
      await tester.pump();
      auth.emit(userB);
      await tester.pump();
      repository.saveGate!.complete();
      // The detail re-reads the inventory for the new session.
      await answerInventory(tester, detailInventory, const []);

      expect(find.byType(Dialog), findsNothing);
      expect(find.textContaining('La sesión cambió'), findsOneWidget);
      expect(controller.isSaved(torre.id), isFalse, reason: 'B never saved it');
      expect(find.text('Guardar'), findsOneWidget);
    });

    testWidgets('A → sign-out → A while saving is also stale', (tester) async {
      final repository = RecordingSavedRepository()..saveGate = Completer();
      final auth = FakeAuthUserSource(userA);
      await pumpDetailWith(tester, repository, auth);

      await tester.tap(find.text('Guardar'));
      await tester.pump();
      auth.emit(null);
      await tester.pump();
      auth.emit(userA);
      await tester.pump();
      repository.saveGate!.complete();
      // The detail re-reads the inventory for the new session.
      await answerInventory(tester, detailInventory, const []);

      expect(find.byType(Dialog), findsNothing);
      expect(find.textContaining('La sesión cambió'), findsOneWidget);
    });

    testWidgets('a late collection of A is not linked for B', (tester) async {
      final repository = GatedSavedRepository();
      await repository.saveModel(userA, torre.id);
      final auth = FakeAuthUserSource(userA);
      await pumpDetailWith(tester, repository, auth);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Guardado'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Nueva colección'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), 'Regalos');
      repository.createGate = Completer();
      await tester.tap(find.text('Crear'));
      await tester.pump();

      auth.emit(userB);
      await tester.pump();
      repository.createGate!.complete();
      // The detail re-reads the inventory for the new session.
      await answerInventory(tester, detailInventory, const []);

      expect(repository.memberships, isEmpty,
          reason: 'no membership is sent for either account');
      expect(find.byType(Dialog), findsNothing,
          reason: 'the dialog of the ended session closed');
    });

    for (final (label, next) in [('A → B', userB), ('sign-out', null)]) {
      testWidgets('an untouched selector with no collections closes on $label',
          (tester) async {
        setPhone(tester);
        final repository = InMemorySavedModelsRepository();
        await repository.saveModel(userA, torre.id);
        final auth = FakeAuthUserSource(userA);
        final controller =
            SavedModelsController(repository: repository, authUserSource: auth)
              ..start();
        addTearDown(controller.dispose);
        await tester.pumpWidget(MaterialApp(
          home: Builder(
            builder: (context) => Scaffold(
              body: TextButton(
                onPressed: () => showSaveToCollectionDialog(context,
                    controller: controller, buildId: torre.id),
                child: const Text('abrir'),
              ),
            ),
          ),
        ));
        await tester.pumpAndSettle();
        await tester.tap(find.text('abrir'));
        await tester.pumpAndSettle();
        expect(find.text('Aún no tienes colecciones.'), findsOneWidget);

        // No interaction at all, then the session changes.
        auth.emit(next);
        await tester.pumpAndSettle();

        expect(find.byType(Dialog), findsNothing);
      });
    }

    test('a session change during the re-read is not a current success',
        () async {
      final repository = GatedSavedRepository();
      final auth = FakeAuthUserSource(userA);
      final controller =
          SavedModelsController(repository: repository, authUserSource: auth)
            ..start();
      addTearDown(controller.dispose);
      await Future<void>.delayed(Duration.zero);
      expect(controller.status, SavedModelsStatus.ready);

      // The write completes; the re-read after it is held.
      repository.loadGate = Completer();
      final save = controller.save(torre.id);
      var settled = false;
      Object? outcome;
      save.then<void>((_) {
        settled = true;
      }, onError: (Object e) {
        settled = true;
        outcome = e;
      });
      await Future<void>.delayed(Duration.zero);
      expect(repository.saves, [torre.id]);
      expect(settled, isFalse, reason: 'waiting on the re-read');

      auth.emit(userB);
      await Future<void>.delayed(Duration.zero);
      repository.loadGate!.complete();
      await Future<void>.delayed(Duration.zero);
      await Future<void>.delayed(Duration.zero);

      expect(settled, isTrue);
      expect(outcome, isA<StaleSessionException>());
      expect(controller.isSaved(torre.id), isFalse, reason: 'B saved nothing');
    });

    test('a write finishing after dispose is stale, not a success', () async {
      final repository = RecordingSavedRepository()..saveGate = Completer();
      final controller = SavedModelsController(
          repository: repository, authUserSource: FakeAuthUserSource(userA))
        ..start();
      await Future<void>.delayed(Duration.zero);
      final save = controller.save(torre.id);
      controller.dispose();
      repository.saveGate!.complete();
      await expectLater(save, throwsA(isA<StaleSessionException>()));
    });
  });

  group('R5 · a failed re-read never undoes a confirmed change', () {
    testWidgets('save succeeds, the re-read fails: still saved, can retry',
        (tester) async {
      final repository = GatedSavedRepository();
      await repository.createCollection(userA, 'Regalos');
      final auth = FakeAuthUserSource(userA);
      final controller = await pumpDetailWith(tester, repository, auth);
      await tester.pumpAndSettle();
      repository.failLoads = true;

      await tester.tap(find.text('Guardar'));
      await tester.pumpAndSettle();

      expect(dialogText('Opcional. El modelo ya está en Todos los guardados.'),
          findsOneWidget);
      expect(find.text('Este modelo ya no está en Guardados.'), findsNothing);
      expect(dialogText('Regalos'), findsOneWidget, reason: 'kept');
      expect(find.textContaining('No se pudo actualizar la lista'),
          findsOneWidget);
      expect(controller.isSaved(torre.id), isTrue);

      repository.failLoads = false;
      await tester.tap(find.widgetWithText(TextButton, 'Reintentar'));
      await tester.pumpAndSettle();
      expect(find.textContaining('No se pudo actualizar'), findsNothing);
      await tester.tap(find.text('Listo'));
      await tester.pumpAndSettle();
      expect(find.text('Guardado'), findsOneWidget);
    });

    testWidgets('a first read that failed is shown as unknown, not empty',
        (tester) async {
      final repository = GatedSavedRepository()..failLoads = true;
      final auth = FakeAuthUserSource(userA);
      final controller = await pumpDetailWith(tester, repository, auth);
      await tester.pumpAndSettle();
      expect(controller.status, SavedModelsStatus.error);

      await tester.tap(find.text('Guardar'));
      await tester.pumpAndSettle();

      expect(dialogText('Opcional. El modelo ya está en Todos los guardados.'),
          findsOneWidget);
      expect(
          find.text('No se pudieron cargar tus colecciones.'), findsOneWidget);
      expect(find.text('Aún no tienes colecciones.'), findsNothing,
          reason: 'unknown is not empty');
    });

    testWidgets('a save that really failed is never shown as saved',
        (tester) async {
      final repository = GatedSavedRepository()..failSaves = true;
      final auth = FakeAuthUserSource(userA);
      final controller = await pumpDetailWith(tester, repository, auth);
      await tester.pumpAndSettle();

      await tester.tap(find.text('Guardar'));
      await tester.pumpAndSettle();

      expect(find.byType(Dialog), findsNothing);
      expect(find.text('El servidor rechazó el guardado.'), findsOneWidget);
      expect(controller.isSaved(torre.id), isFalse);
      expect(find.text('Guardar'), findsOneWidget);
    });

    testWidgets('Guardados keeps the grid and offers a retry', (tester) async {
      setPhone(tester);
      final repository = GatedSavedRepository();
      await repository.saveModel(userA, torre.id);
      final auth = FakeAuthUserSource(userA);
      final controller =
          SavedModelsController(repository: repository, authUserSource: auth)
            ..start();
      addTearDown(controller.dispose);
      await tester.pumpWidget(MaterialApp(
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
      repository.failLoads = true;
      await controller.refresh();
      await tester.pumpAndSettle();

      expect(find.text('Todos los guardados'), findsOneWidget);
      expect(find.text('1 modelo'), findsOneWidget);
      expect(
          find.byKey(const ValueKey('saved-refresh-failed')), findsOneWidget);
    });
  });
}

class _OpensDraft extends StatelessWidget {
  const _OpensDraft();

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () => Navigator.of(context)
                .push(MaterialPageRoute<void>(builder: (_) => const _Draft())),
            child: const Text('abrir borrador'),
          ),
        ),
      );
}

class _Draft extends StatefulWidget {
  const _Draft();

  @override
  State<_Draft> createState() => _DraftState();
}

class _DraftState extends State<_Draft> {
  @override
  Widget build(BuildContext context) =>
      const Scaffold(body: Center(child: TextField()));
}

class _SeeMore extends StatelessWidget {
  const _SeeMore();

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () => AppShellScope.maybeOf(context)!
                .goTo(AppTab.build, section: BuildSection.withMyPieces),
            child: const Text('ver más'),
          ),
        ),
      );
}

class _OpensLocked extends StatelessWidget {
  const _OpensLocked();

  @override
  Widget build(BuildContext context) => Scaffold(
        body: Center(
          child: TextButton(
            onPressed: () => Navigator.of(context).push(MaterialPageRoute<void>(
              builder: (_) => const PopScope(
                canPop: false,
                child: Scaffold(body: Center(child: Text('ajuste en curso'))),
              ),
            )),
            child: const Text('abrir bloqueada'),
          ),
        ),
      );
}
