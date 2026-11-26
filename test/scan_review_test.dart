// Offline tests for M2.4 saving and review: the review screen and its
// controller against a fake repository, the pending-scans list, the photo
// overlay, and one end-to-end run over an in-memory HTTP client proving that
// nothing writes to the inventory or calls confirm_scan.

import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';

import 'package:camera_test_app/data/detector_prediction.dart';
import 'package:camera_test_app/data/inventory_repository.dart';
import 'package:camera_test_app/data/scan_repository.dart';
import 'package:camera_test_app/ui/inventory/inventory_page.dart';
import 'package:camera_test_app/ui/scan/pending_scans_page.dart';
import 'package:camera_test_app/ui/scan/scan_image_view.dart';
import 'package:camera_test_app/ui/scan/scan_review_controller.dart';
import 'package:camera_test_app/ui/scan/scan_review_page.dart';
import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import 'support/inventory_fakes.dart';
import 'support/scan_fakes.dart';

const userA = 'user-a';
const userB = 'user-b';

/// The catalog the correction picker lists in these tests.
const testCatalog = [
  CatalogPart(partNumber: '3001', name: 'Brick 2 x 4', imagePath: null),
  CatalogPart(partNumber: '3003', name: 'Brick 2 x 2', imagePath: null),
  CatalogPart(partNumber: '3023', name: 'Plate 1 x 2', imagePath: null),
];

const sixPredictions = [
  DetectorPrediction(
      classId: 0,
      rawClass: '3003',
      confidence: 0.91,
      bboxX: 0.25,
      bboxY: 0.3,
      bboxWidth: 0.1,
      bboxHeight: 0.12),
  DetectorPrediction(
      classId: 1,
      rawClass: '3001',
      confidence: 0.88,
      bboxX: 0.5,
      bboxY: 0.5,
      bboxWidth: 0.2,
      bboxHeight: 0.15),
  DetectorPrediction(
      classId: 1,
      rawClass: '3001',
      confidence: 0.88,
      bboxX: 0.5,
      bboxY: 0.5,
      bboxWidth: 0.2,
      bboxHeight: 0.15),
  DetectorPrediction(
      classId: 15,
      rawClass: '3040',
      confidence: 0.4,
      bboxX: 0.1,
      bboxY: 0.9,
      bboxWidth: 0.05,
      bboxHeight: 0.05),
  DetectorPrediction(
      classId: 0,
      rawClass: '3001',
      confidence: 1,
      bboxX: 1,
      bboxY: 0,
      bboxWidth: 0.05,
      bboxHeight: 0.05),
  DetectorPrediction(
      classId: 1,
      rawClass: '3003',
      confidence: 0.5,
      bboxX: 0.75,
      bboxY: 0.8,
      bboxWidth: 0.08,
      bboxHeight: 0.09),
];

/// A 1×1 transparent PNG.
const kTransparentPng = <int>[
  0x89,
  0x50,
  0x4E,
  0x47,
  0x0D,
  0x0A,
  0x1A,
  0x0A,
  0x00,
  0x00,
  0x00,
  0x0D,
  0x49,
  0x48,
  0x44,
  0x52,
  0x00,
  0x00,
  0x00,
  0x01,
  0x00,
  0x00,
  0x00,
  0x01,
  0x08,
  0x06,
  0x00,
  0x00,
  0x00,
  0x1F,
  0x15,
  0xC4,
  0x89,
  0x00,
  0x00,
  0x00,
  0x0A,
  0x49,
  0x44,
  0x41,
  0x54,
  0x78,
  0x9C,
  0x63,
  0x00,
  0x01,
  0x00,
  0x00,
  0x05,
  0x00,
  0x01,
  0x0D,
  0x0A,
  0x2D,
  0xB4,
  0x00,
  0x00,
  0x00,
  0x00,
  0x49,
  0x45,
  0x4E,
  0x44,
  0xAE,
  0x42,
  0x60,
  0x82,
];

ScanDraft draftFor({
  String owner = userA,
  ImageProvider? image,
  List<DetectorPrediction> predictions = sixPredictions,
  String scanId = 'scan-draft-1',
}) {
  return ScanDraft(
    ownerUserId: owner,
    source: 'camera',
    result: DetectorResult(
      modelId: 'aedifica/13',
      imageWidth: 3024,
      imageHeight: 4032,
      predictions: predictions,
    ),
    image: image,
    scanId: scanId,
  );
}

Future<Size?> analyzedSize(ImageProvider _) async => const Size(3024, 4032);

late GlobalKey<NavigatorState> navigatorKey;

/// A base route with the review pushed on top, on a tall surface so every
/// detection card is built.
Future<void> pumpReview(
  WidgetTester tester, {
  ScanDraft? draft,
  String? scanId,
  required ScanRepository repository,
  required FakeAuthUserSource auth,
  InventoryRepository? inventory,
  ImageSizeResolver sizeResolver = analyzedSize,
  bool settle = true,
}) async {
  tester.view.physicalSize = const Size(900, 3200);
  tester.view.devicePixelRatio = 1;
  addTearDown(tester.view.reset);

  final reviewInventory = inventory ?? FakeInventoryRepository();
  if (reviewInventory is FakeInventoryRepository &&
      reviewInventory.catalog.isEmpty) {
    reviewInventory.catalog = testCatalog;
  }
  navigatorKey = GlobalKey<NavigatorState>();
  await tester.pumpWidget(MaterialApp(
    navigatorKey: navigatorKey,
    home: const Scaffold(body: Text('base')),
  ));
  navigatorKey.currentState!.push(MaterialPageRoute<void>(
    builder: (context) => ScanReviewPage(
      draft: draft,
      scanId: scanId,
      scanRepository: repository,
      inventoryRepository: reviewInventory,
      authUserSource: auth,
      imageSizeResolver: sizeResolver,
      partImageBuilder: (context, imagePath) => const SizedBox.shrink(),
    ),
  ));
  if (settle) {
    await tester.pumpAndSettle();
  } else {
    await tester.pump();
    await tester.pump(const Duration(milliseconds: 500));
  }
}

Finder inCard(String detectionId, Finder matching) => find.descendant(
      of: find.byKey(ValueKey('detection-$detectionId')),
      matching: matching,
    );

Finder cardButton(String detectionId, String label) =>
    inCard(detectionId, find.widgetWithText(TextButton, label));

TextButton button(WidgetTester tester, Finder finder) =>
    tester.widget<TextButton>(finder);

ModalRoute<Object?> reviewRoute(WidgetTester tester) =>
    ModalRoute.of(tester.element(find.byType(ScanReviewPage)))!;

void main() {
  group('Saving a draft', () {
    testWidgets('saves once on open and lists the stored rows', (tester) async {
      final repository = FakeScanRepository();
      final draft = draftFor();
      await pumpReview(tester,
          draft: draft,
          repository: repository,
          auth: FakeAuthUserSource(userA));

      expect(repository.resolveCalls, 1);
      expect(repository.createCalls, hasLength(1));
      final call = repository.createCalls.single;
      expect(call.scanId, draft.scanId);
      expect(call.detectorModelId, 'model-aedifica-11');
      expect(call.source, 'camera');
      expect(call.payload, [for (final p in sixPredictions) p.toRpcJson()]);
      expect(repository.loadCalls, [draft.scanId]);

      expect(find.text('6 detecciones · 6 pendientes'), findsOneWidget);
      expect(find.text('Etiqueta "3003" · 91 %'), findsOneWidget);
      expect(find.text('Pieza predicha: 3003 · Brick 2 x 2'), findsOneWidget);
      expect(find.text('Pieza predicha: 3001 · Brick 2 x 4'), findsNWidgets(2));
      expect(find.textContaining('No reconocida'), findsNWidgets(3));
      expect(find.text('Pendiente de revisión'), findsNWidgets(6));
      expect(find.textContaining('Revisar no agrega piezas a tu inventario'),
          findsOneWidget);
      expect(find.textContaining('La foto de este escaneo no está disponible'),
          findsOneWidget);
      // No M2.5 confirmation from here.
      expect(find.textContaining('Confirmar'), findsNothing);
    });

    test('a draft gets its UUID when it is made, before any attempt', () {
      final first = ScanDraft(
        ownerUserId: userA,
        source: 'gallery',
        result: draftFor().result,
      );
      final second = ScanDraft(
        ownerUserId: userA,
        source: 'gallery',
        result: draftFor().result,
      );
      final v4 = RegExp(
          r'^[0-9a-f]{8}-[0-9a-f]{4}-4[0-9a-f]{3}-[89ab][0-9a-f]{3}-[0-9a-f]{12}$');
      expect(first.scanId, matches(v4));
      expect(first.scanId, first.scanId);
      expect(first.scanId, isNot(second.scanId));
    });

    testWidgets(
        'an uncertain save is retried by hand with the same id and '
        'payload', (tester) async {
      final repository = FakeScanRepository();
      var attempts = 0;
      repository.createHandler = (call) async {
        attempts++;
        if (attempts == 1) {
          throw const ScanWriteException(ScanWriteFailure.uncertain);
        }
        return repository.serverCreate(call);
      };
      await pumpReview(tester,
          draft: draftFor(),
          repository: repository,
          auth: FakeAuthUserSource(userA));

      expect(
          find.textContaining('No pudimos confirmar si el escaneo se guardó'),
          findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      expect(repository.createCalls, hasLength(1));
      expect(repository.loadCalls, isEmpty);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Reintentar'));
      await tester.pumpAndSettle();

      expect(repository.createCalls, hasLength(2));
      final first = repository.createCalls[0];
      final retry = repository.createCalls[1];
      expect(retry.scanId, first.scanId);
      expect(retry.detectorModelId, first.detectorModelId);
      expect(retry.source, first.source);
      expect(retry.payload, first.payload);
      expect(repository.resolveCalls, 1);
      expect(find.text('6 detecciones · 6 pendientes'), findsOneWidget);
    });

    testWidgets('a recognised retry shows the rows already stored',
        (tester) async {
      final repository = FakeScanRepository();
      final draft = draftFor();
      // An earlier attempt saved the scan and one row was already reviewed.
      repository.serverCreate(CreateCall(
          draft.scanId, 'model-aedifica-11', 'camera', sixPredictions));
      repository.serverReview(
          const ReviewCall('det-1', DetectionReviewStatus.accepted, '3003'));

      await pumpReview(tester,
          draft: draft,
          repository: repository,
          auth: FakeAuthUserSource(userA));

      expect(repository.createCalls, hasLength(1));
      expect(repository.loadCalls, [draft.scanId]);
      expect(inCard('det-1', find.text('Aceptada: 3003 · Brick 2 x 2')),
          findsOneWidget);
      expect(find.text('6 detecciones · 5 pendientes'), findsOneWidget);
    });

    testWidgets('a draft from another account is never saved', (tester) async {
      final repository = FakeScanRepository();
      await pumpReview(tester,
          draft: draftFor(owner: userA),
          repository: repository,
          auth: FakeAuthUserSource(userB));

      expect(find.textContaining('La sesión cambió'), findsOneWidget);
      expect(repository.resolveCalls, 0);
      expect(repository.createCalls, isEmpty);
    });
  });

  group('Reviewing', () {
    testWidgets('accept, correct and reject send only the reviewed row',
        (tester) async {
      final repository = FakeScanRepository();
      final inventory = FakeInventoryRepository();
      await pumpReview(tester,
          draft: draftFor(),
          repository: repository,
          inventory: inventory,
          auth: FakeAuthUserSource(userA));

      await tester.tap(cardButton('det-1', 'Aceptar'));
      await tester.pumpAndSettle();
      expect(repository.reviewCalls,
          [const ReviewCall('det-1', DetectionReviewStatus.accepted, '3003')]);
      expect(inCard('det-1', find.text('Aceptada: 3003 · Brick 2 x 2')),
          findsOneWidget);
      expect(find.text('6 detecciones · 5 pendientes'), findsOneWidget);

      // Unrecognised: cannot be accepted, only corrected or rejected.
      expect(button(tester, cardButton('det-4', 'Aceptar')).onPressed, isNull);
      await tester.tap(cardButton('det-4', 'Corregir'));
      await tester.pumpAndSettle();
      expect(find.text('Corregir detección'), findsOneWidget);
      // The picker lists the catalog it read once; typing filters it.
      expect(inventory.catalogCalls, 1);
      await tester.enterText(find.byType(TextField), '3023');
      await tester.pump();
      await tester.tap(find.text('Pieza 3023'));
      await tester.pumpAndSettle();
      expect(repository.reviewCalls.last,
          const ReviewCall('det-4', DetectionReviewStatus.corrected, '3023'));
      expect(inCard('det-4', find.text('Corregida: 3023 · Plate 1 x 2')),
          findsOneWidget);

      await tester.tap(cardButton('det-2', 'Rechazar'));
      await tester.pumpAndSettle();
      expect(repository.reviewCalls.last,
          const ReviewCall('det-2', DetectionReviewStatus.rejected, null));
      expect(inCard('det-2', find.text('Rechazada')), findsOneWidget);

      // Reviewing again is allowed while the scan is pending.
      await tester.tap(cardButton('det-2', 'Aceptar'));
      await tester.pumpAndSettle();
      expect(repository.reviewCalls.last,
          const ReviewCall('det-2', DetectionReviewStatus.accepted, '3001'));
      expect(inCard('det-2', find.text('Aceptada: 3001 · Brick 2 x 4')),
          findsOneWidget);
      expect(repository.reviewCalls, hasLength(4));
      expect(find.text('6 detecciones · 3 pendientes'), findsOneWidget);
    });

    testWidgets('closing the part picker without a choice sends nothing',
        (tester) async {
      final repository = FakeScanRepository();
      await pumpReview(tester,
          draft: draftFor(),
          repository: repository,
          auth: FakeAuthUserSource(userA));

      await tester.tap(cardButton('det-4', 'Corregir'));
      await tester.pumpAndSettle();
      await tester.pageBack();
      await tester.pumpAndSettle();

      expect(repository.reviewCalls, isEmpty);
      expect(
          inCard('det-4', find.text('Pendiente de revisión')), findsOneWidget);
    });

    testWidgets('zero affected rows is not success; the real state reloads',
        (tester) async {
      final repository = FakeScanRepository();
      final draft = draftFor();
      await pumpReview(tester,
          draft: draft,
          repository: repository,
          auth: FakeAuthUserSource(userA));
      // Meanwhile the scan stopped being pending elsewhere.
      repository.stored[draft.scanId] =
          withScan(repository.stored[draft.scanId]!, status: 'cancelled');

      await tester.tap(cardButton('det-1', 'Aceptar'));
      await tester.pumpAndSettle();

      expect(repository.reviewCalls, hasLength(1));
      expect(find.textContaining('este escaneo ya no admite cambios'),
          findsOneWidget);
      expect(repository.loadCalls, hasLength(2));
      expect(
          inCard('det-1', find.text('Pendiente de revisión')), findsOneWidget);
      expect(find.textContaining('ya no está pendiente de revisión'),
          findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Aceptar'), findsNothing);
    });

    testWidgets('only one review is in flight; leaving waits for it',
        (tester) async {
      final repository = FakeScanRepository();
      final pending = Completer<void>();
      repository.reviewHandler = (call) => pending.future;
      await pumpReview(tester,
          draft: draftFor(),
          repository: repository,
          auth: FakeAuthUserSource(userA));
      final route = reviewRoute(tester);

      await tester.tap(cardButton('det-1', 'Aceptar'));
      await tester.pump();
      expect(button(tester, cardButton('det-1', 'Aceptar')).onPressed, isNull);
      expect(button(tester, cardButton('det-2', 'Rechazar')).onPressed, isNull);
      await tester.tap(cardButton('det-1', 'Aceptar'), warnIfMissed: false);
      await tester.tap(cardButton('det-2', 'Rechazar'), warnIfMissed: false);
      await tester.pump();
      expect(repository.reviewCalls, hasLength(1));

      await tester.pageBack();
      await tester.pump();
      expect(route.isCurrent, isTrue);
      expect(find.text('Espera a que termine la operación.'), findsOneWidget);

      repository.serverReview(repository.reviewCalls.single);
      pending.complete();
      await tester.pumpAndSettle();
      expect(inCard('det-1', find.text('Aceptada: 3003 · Brick 2 x 2')),
          findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('base'), findsOneWidget);
      expect(repository.reviewCalls, hasLength(1));
    });

    testWidgets('cancelling needs confirmation and deletes nothing',
        (tester) async {
      final repository = FakeScanRepository();
      final draft = draftFor();
      await pumpReview(tester,
          draft: draft,
          repository: repository,
          auth: FakeAuthUserSource(userA));

      await tester.tap(find.widgetWithText(TextButton, 'Cancelar escaneo'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('Volver'));
      await tester.pumpAndSettle();
      expect(repository.cancelCalls, isEmpty);

      await tester.tap(find.widgetWithText(TextButton, 'Cancelar escaneo'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ElevatedButton, 'Cancelar escaneo'));
      await tester.pumpAndSettle();

      expect(repository.cancelCalls, [draft.scanId]);
      expect(repository.stored[draft.scanId]!.status, 'cancelled');
      expect(repository.stored[draft.scanId]!.detections, hasLength(6));
      expect(find.textContaining('ya no está pendiente de revisión'),
          findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Rechazar'), findsNothing);
    });
  });

  group('Session and navigation', () {
    testWidgets('leaving is blocked while saving, then allowed',
        (tester) async {
      final repository = FakeScanRepository();
      final pending = Completer<CreateScanResult>();
      repository.createHandler = (call) => pending.future;
      final draft = draftFor();
      await pumpReview(tester,
          draft: draft,
          repository: repository,
          auth: FakeAuthUserSource(userA),
          settle: false);
      final route = reviewRoute(tester);

      await tester.pageBack();
      await tester.pump();
      expect(route.isCurrent, isTrue);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(route.isCurrent, isTrue);

      pending.complete(repository.serverCreate(repository.createCalls.single));
      await tester.pumpAndSettle();
      expect(find.text('6 detecciones · 6 pendientes'), findsOneWidget);

      // Leaving keeps the saved, still pending scan.
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('base'), findsOneWidget);
      expect(repository.stored[draft.scanId]!.status, 'pending_review');
    });

    testWidgets('signing out while saving drops the draft and the late answer',
        (tester) async {
      final repository = FakeScanRepository();
      final pending = Completer<CreateScanResult>();
      repository.createHandler = (call) => pending.future;
      final auth = FakeAuthUserSource(userA);
      await pumpReview(tester,
          draft: draftFor(), repository: repository, auth: auth, settle: false);

      auth.emit(null);
      await tester.pump();
      expect(find.text('Inicia sesión para guardar y revisar escaneos.'),
          findsOneWidget);

      pending.complete(repository.serverCreate(repository.createCalls.single));
      await tester.pumpAndSettle();
      expect(repository.loadCalls, isEmpty);
      expect(find.text('Inicia sesión para guardar y revisar escaneos.'),
          findsOneWidget);
      expect(find.textContaining('Etiqueta'), findsNothing);
    });

    testWidgets('switching accounts hides the rows and ignores a late load',
        (tester) async {
      final repository = FakeScanRepository();
      final auth = FakeAuthUserSource(userA);
      final draft = draftFor();
      await pumpReview(tester,
          draft: draft, repository: repository, auth: auth);
      expect(find.textContaining('Etiqueta'), findsNWidgets(6));

      // A zero-row review triggers a reload that is still pending when the
      // account changes.
      final lateLoad = Completer<ScanRecord?>();
      repository.reviewHandler = (call) async =>
          throw const ScanWriteException(ScanWriteFailure.notEditable);
      repository.loadHandler = (scanId) => lateLoad.future;
      await tester.tap(cardButton('det-1', 'Aceptar'));
      await tester.pump();
      expect(repository.loadCalls, hasLength(2));

      auth.emit(userB);
      await tester.pump();
      expect(find.textContaining('La sesión cambió'), findsOneWidget);
      expect(find.textContaining('Etiqueta'), findsNothing);

      lateLoad.complete(repository.stored[draft.scanId]);
      await tester.pumpAndSettle();
      expect(find.textContaining('La sesión cambió'), findsOneWidget);
      expect(find.textContaining('Etiqueta'), findsNothing);
    });

    testWidgets('a pending scan reopens without its photo', (tester) async {
      final repository = FakeScanRepository();
      repository.serverCreate(CreateCall(
          'scan-old', 'model-aedifica-11', 'gallery', sixPredictions));
      await pumpReview(tester,
          scanId: 'scan-old',
          repository: repository,
          auth: FakeAuthUserSource(userA));

      expect(repository.createCalls, isEmpty);
      expect(repository.loadCalls, ['scan-old']);
      expect(find.textContaining('La foto de este escaneo no está disponible'),
          findsOneWidget);
      expect(find.byType(ScanImageView), findsNothing);

      await tester.tap(cardButton('det-3', 'Rechazar'));
      await tester.pumpAndSettle();
      expect(repository.reviewCalls.single,
          const ReviewCall('det-3', DetectionReviewStatus.rejected, null));
    });
  });

  group('Photo overlay', () {
    test('boxes map onto the contained image rectangle, margins included', () {
      // A portrait 3024×4032 photo in a 300×300 box: 225×300, centred.
      final rect =
          containedImageRect(const Size(3024, 4032), const Size(300, 300));
      expect(rect, const Rect.fromLTWH(37.5, 0, 225, 300));

      final box = detectionRect(
        storedDetection('d', sixPredictions.first),
        rect,
      );
      // Centre (0.25, 0.3), size (0.1, 0.12) of the 225×300 image.
      expect(box.left, closeTo(37.5 + 0.25 * 225 - 22.5 / 2, 1e-9));
      expect(box.top, closeTo(0.3 * 300 - 36 / 2, 1e-9));
      expect(box.width, closeTo(22.5, 1e-9));
      expect(box.height, closeTo(36, 1e-9));
    });

    testWidgets('draws numbered boxes when the photo matches the analysis',
        (tester) async {
      final repository = FakeScanRepository();
      await pumpReview(tester,
          draft:
              draftFor(image: MemoryImage(Uint8List.fromList(kTransparentPng))),
          repository: repository,
          auth: FakeAuthUserSource(userA));

      expect(find.byType(ScanImageView), findsOneWidget);
      for (var i = 1; i <= 6; i++) {
        expect(find.byKey(ValueKey('scan-box-$i')), findsOneWidget);
      }
      // Box 1 sits where detectionRect puts it inside the view.
      final view = tester.getRect(find.byType(ScanImageView));
      final container = Size(view.width, 360);
      final expected = detectionRect(
        storedDetection('d', sixPredictions.first),
        containedImageRect(const Size(3024, 4032), container),
      ).shift(view.topLeft);
      final actual = tester.getRect(find.byKey(const ValueKey('scan-box-1')));
      expect(actual.left, closeTo(expected.left, 0.01));
      expect(actual.top, closeTo(expected.top, 0.01));
      expect(actual.width, closeTo(expected.width, 0.01));
      expect(actual.height, closeTo(expected.height, 0.01));
    });

    testWidgets('labels are small and see-through; a tap opens the zoom view',
        (tester) async {
      final repository = FakeScanRepository();
      await pumpReview(tester,
          draft:
              draftFor(image: MemoryImage(Uint8List.fromList(kTransparentPng))),
          repository: repository,
          auth: FakeAuthUserSource(userA));

      final labelFinder = find.byKey(const ValueKey('scan-label-1'));
      final text = tester.widget<Text>(
          find.descendant(of: labelFinder, matching: find.byType(Text)));
      expect(text.style?.fontSize, 6);
      final background = tester.widget<Container>(
          find.descendant(of: labelFinder, matching: find.byType(Container)));
      expect(background.color!.a, lessThan(1));
      expect(find.text('Toca la foto para ampliarla.'), findsOneWidget);

      await tester.tap(find.byKey(const ValueKey('scan-photo')));
      await tester.pumpAndSettle();
      expect(find.text('Foto del escaneo'), findsOneWidget);
      expect(find.byKey(const ValueKey('scan-photo-zoom')), findsOneWidget);
      // The same numbered boxes, and no nested zoom.
      for (var i = 1; i <= 6; i++) {
        expect(find.byKey(ValueKey('scan-box-$i')), findsOneWidget);
      }
      expect(find.byKey(const ValueKey('scan-photo')), findsNothing);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('Foto del escaneo'), findsNothing);
      expect(find.byKey(const ValueKey('scan-box-1')), findsOneWidget);
    });

    testWidgets('detections are reviewed from the zoom view; both views update',
        (tester) async {
      final repository = FakeScanRepository();
      final inventory = FakeInventoryRepository();
      await pumpReview(tester,
          draft:
              draftFor(image: MemoryImage(Uint8List.fromList(kTransparentPng))),
          repository: repository,
          inventory: inventory,
          auth: FakeAuthUserSource(userA));
      await tester.tap(find.byKey(const ValueKey('scan-photo')));
      await tester.pumpAndSettle();
      expect(find.textContaining('Toca una etiqueta o caja para revisarla'),
          findsOneWidget);

      Finder sheetButton(String id, String label) => find.descendant(
          of: find.byKey(ValueKey('zoom-detection-$id')),
          matching: find.widgetWithText(TextButton, label));
      Finder label(int n) => find.byKey(ValueKey('scan-label-$n'));
      Color labelColor(int n) => tester
          .widget<Container>(
              find.descendant(of: label(n), matching: find.byType(Container)))
          .color!;

      // Tap a label: its card opens; Aceptar closes it and recolours the box.
      final pendingColor = labelColor(1);
      await tester.tap(label(1));
      await tester.pumpAndSettle();
      expect(
          find.byKey(const ValueKey('zoom-detection-det-1')), findsOneWidget);
      await tester.tap(sheetButton('det-1', 'Aceptar'));
      await tester.pumpAndSettle();
      expect(repository.reviewCalls,
          [const ReviewCall('det-1', DetectionReviewStatus.accepted, '3003')]);
      expect(find.byKey(const ValueKey('zoom-detection-det-1')), findsNothing);
      expect(labelColor(1), isNot(pendingColor));
      expect(find.text('Foto del escaneo'), findsOneWidget);

      // Tap a box: correct through the part picker, back on the zoom view.
      await tester.tap(find.byKey(const ValueKey('scan-box-4')));
      await tester.pumpAndSettle();
      await tester.tap(sheetButton('det-4', 'Corregir'));
      await tester.pumpAndSettle();
      expect(find.text('Corregir detección'), findsOneWidget);
      await tester.enterText(find.byType(TextField), '3023');
      await tester.pump();
      await tester.tap(find.text('Pieza 3023'));
      await tester.pumpAndSettle();
      expect(repository.reviewCalls.last,
          const ReviewCall('det-4', DetectionReviewStatus.corrected, '3023'));
      expect(find.text('Foto del escaneo'), findsOneWidget);
      expect(
          find.descendant(of: label(4), matching: find.text('4 - Plate 1 x 2')),
          findsOneWidget);

      await tester.tap(label(2));
      await tester.pumpAndSettle();
      await tester.tap(sheetButton('det-2', 'Rechazar'));
      await tester.pumpAndSettle();
      expect(repository.reviewCalls.last,
          const ReviewCall('det-2', DetectionReviewStatus.rejected, null));

      // A tap away from every detection opens nothing.
      final view =
          tester.getRect(find.byKey(const ValueKey('scan-photo-zoom')));
      await tester.tapAt(view.bottomRight - const Offset(5, 5));
      await tester.pumpAndSettle();
      expect(find.byType(BottomSheet), findsNothing);

      // The list already shows the three reviews.
      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(inCard('det-1', find.text('Aceptada: 3003 · Brick 2 x 2')),
          findsOneWidget);
      expect(inCard('det-4', find.text('Corregida: 3023 · Plate 1 x 2')),
          findsOneWidget);
      expect(inCard('det-2', find.text('Rechazada')), findsOneWidget);
      expect(find.text('6 detecciones · 3 pendientes'), findsOneWidget);
      expect(repository.reviewCalls, hasLength(3));
    });

    test('a tap picks the label first, then the smallest box', () {
      const big = Rect.fromLTWH(0, 0, 100, 100);
      const small = Rect.fromLTWH(40, 40, 10, 10);
      const labels = [
        Rect.fromLTWH(0, 100, 40, 8),
        Rect.fromLTWH(40, 32, 40, 8),
      ];
      int? at(Offset p) =>
          detectionIndexAt(p, boxes: const [big, small], labels: labels);
      expect(at(const Offset(45, 45)), 1); // inside both boxes: the smaller
      expect(at(const Offset(20, 20)), 0);
      expect(at(const Offset(60, 35)), 1); // its label
      expect(at(const Offset(10, 104)), 0); // label outside the boxes
      // An exact hit beats a neighbour's padded area.
      expect(at(const Offset(39, 104)), 0);
      // Slop reaches a tiny target just outside it; nothing far away.
      expect(at(const Offset(102, 50)), 0);
      expect(at(const Offset(150, 150)), isNull);
    });

    testWidgets('a photo that does not match is shown without boxes',
        (tester) async {
      final repository = FakeScanRepository();
      await pumpReview(tester,
          draft:
              draftFor(image: MemoryImage(Uint8List.fromList(kTransparentPng))),
          repository: repository,
          auth: FakeAuthUserSource(userA),
          // e.g. decoded without applying the EXIF rotation.
          sizeResolver: (_) async => const Size(4032, 3024));

      expect(find.byType(ScanImageView), findsOneWidget);
      expect(find.byKey(const ValueKey('scan-box-1')), findsNothing);
      expect(find.textContaining('no coincide con la imagen analizada'),
          findsOneWidget);
      expect(find.textContaining('Etiqueta'), findsNWidgets(6));
    });

    testWidgets('the default resolver reads the decoded size', (tester) async {
      final size = await tester.runAsync(() => resolveDecodedImageSize(
          MemoryImage(Uint8List.fromList(kTransparentPng))));
      expect(size, const Size(1, 1));
    });
  });

  group('Pending scans', () {
    testWidgets('lists pending scans, reopens one and refreshes on return',
        (tester) async {
      final repository = FakeScanRepository();
      repository.serverCreate(
          CreateCall('scan-1', 'model-aedifica-11', 'camera', sixPredictions));
      repository.serverCreate(CreateCall('scan-2', 'model-aedifica-11',
          'gallery', sixPredictions.take(2).toList()));
      repository.stored['scan-2'] =
          withScan(repository.stored['scan-2']!, status: 'cancelled');
      final auth = FakeAuthUserSource(userA);

      await tester.pumpWidget(MaterialApp(
        home: PendingScansPage(
          scanRepository: repository,
          inventoryRepository: FakeInventoryRepository(),
          authUserSource: auth,
        ),
      ));
      await tester.pumpAndSettle();

      expect(repository.listCalls, [userA]);
      expect(find.text('6 detecciones'), findsOneWidget);
      expect(find.text('2 detecciones'), findsNothing);

      await tester.tap(find.text('6 detecciones'));
      await tester.pumpAndSettle();
      expect(find.text('Revisar escaneo'), findsOneWidget);
      expect(repository.loadCalls, ['scan-1']);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(repository.listCalls, [userA, userA]);

      // Idle screen: one pump only delivers the auth event; settle draws it.
      auth.emit(null);
      await tester.pumpAndSettle();
      expect(find.text('6 detecciones'), findsNothing);
      expect(find.text('Inicia sesión para ver tus escaneos pendientes.'),
          findsOneWidget);
    });

    testWidgets('«Mi inventario» opens the pending scans', (tester) async {
      final inventory = FakeInventoryRepository();
      final scans = FakeScanRepository();
      await tester.pumpWidget(MaterialApp(
        home: InventoryPage(
          repository: inventory,
          authUserSource: FakeAuthUserSource(userA),
          partImageBuilder: (context, path) => const Icon(Icons.extension),
          scanRepository: scans,
        ),
      ));
      inventory.pending.single.complete(const []);
      await tester.pumpAndSettle();

      await tester.tap(find.byTooltip('Escaneos pendientes'));
      await tester.pumpAndSettle();
      expect(find.text('Escaneos pendientes'), findsOneWidget);
      expect(scans.listCalls, [userA]);
      expect(find.text('No tienes escaneos pendientes de revisión.'),
          findsOneWidget);
    });

    testWidgets('signed out, «Mi inventario» shows no pending-scans entry',
        (tester) async {
      await tester.pumpWidget(MaterialApp(
        home: InventoryPage(
          repository: FakeInventoryRepository(),
          authUserSource: FakeAuthUserSource(null),
          scanRepository: FakeScanRepository(),
        ),
      ));
      expect(find.byTooltip('Escaneos pendientes'), findsNothing);
    });
  });

  group('Aceptar todas', () {
    // det-1, det-2: pending + recognised → the only targets.
    // det-3 accepted, det-4 rejected (recognised), det-5 corrected,
    // det-6 / det-7 pending but unrecognised.
    const mixedPredictions = [
      DetectorPrediction(
          classId: 0,
          rawClass: '3003',
          confidence: 0.9,
          bboxX: 0.1,
          bboxY: 0.1,
          bboxWidth: 0.1,
          bboxHeight: 0.1),
      DetectorPrediction(
          classId: 1,
          rawClass: '3001',
          confidence: 0.8,
          bboxX: 0.2,
          bboxY: 0.2,
          bboxWidth: 0.1,
          bboxHeight: 0.1),
      DetectorPrediction(
          classId: 1,
          rawClass: '3001',
          confidence: 0.8,
          bboxX: 0.3,
          bboxY: 0.3,
          bboxWidth: 0.1,
          bboxHeight: 0.1),
      DetectorPrediction(
          classId: 0,
          rawClass: '3003',
          confidence: 0.7,
          bboxX: 0.4,
          bboxY: 0.4,
          bboxWidth: 0.1,
          bboxHeight: 0.1),
      DetectorPrediction(
          classId: 1,
          rawClass: '3001',
          confidence: 0.6,
          bboxX: 0.5,
          bboxY: 0.5,
          bboxWidth: 0.1,
          bboxHeight: 0.1),
      DetectorPrediction(
          classId: 15,
          rawClass: '3040',
          confidence: 0.5,
          bboxX: 0.6,
          bboxY: 0.6,
          bboxWidth: 0.1,
          bboxHeight: 0.1),
      DetectorPrediction(
          classId: 0,
          rawClass: '3001',
          confidence: 0.4,
          bboxX: 0.7,
          bboxY: 0.7,
          bboxWidth: 0.1,
          bboxHeight: 0.1),
    ];

    FakeScanRepository mixedScan() {
      final repository = FakeScanRepository();
      repository.serverCreate(CreateCall(
          'scan-mixed', 'model-aedifica-11', 'camera', mixedPredictions));
      repository.serverReview(
          const ReviewCall('det-3', DetectionReviewStatus.accepted, '3001'));
      repository.serverReview(
          const ReviewCall('det-4', DetectionReviewStatus.rejected, null));
      repository.serverReview(
          const ReviewCall('det-5', DetectionReviewStatus.corrected, '3023'));
      return repository;
    }

    /// A saved scan with sixPredictions: det-1..det-3 are recognised.
    FakeScanRepository sixScan() {
      final repository = FakeScanRepository();
      repository.serverCreate(CreateCall(
          'scan-six', 'model-aedifica-11', 'camera', sixPredictions));
      return repository;
    }

    OutlinedButton acceptAll(WidgetTester tester, int count) =>
        tester.widget<OutlinedButton>(
            find.widgetWithText(OutlinedButton, 'Aceptar todas ($count)'));

    Future<void> confirmAcceptAll(WidgetTester tester, int count) async {
      await tester.tap(find.text('Aceptar todas ($count)'));
      await tester.pumpAndSettle();
      expect(find.text('Aceptar $count detecciones'), findsOneWidget);
      expect(find.textContaining('todavía no agrega piezas a tu inventario'),
          findsOneWidget);
      await tester.tap(find.widgetWithText(ElevatedButton, 'Aceptar todas'));
      await tester.pump();
    }

    testWidgets('accepts only pending recognised rows, one after another',
        (tester) async {
      final repository = mixedScan();
      await pumpReview(tester,
          scanId: 'scan-mixed',
          repository: repository,
          auth: FakeAuthUserSource(userA));

      expect(acceptAll(tester, 2).onPressed, isNotNull);
      await confirmAcceptAll(tester, 2);
      await tester.pumpAndSettle();

      expect(repository.reviewCalls, const [
        ReviewCall('det-1', DetectionReviewStatus.accepted, '3003'),
        ReviewCall('det-2', DetectionReviewStatus.accepted, '3001'),
      ]);
      expect(inCard('det-1', find.text('Aceptada: 3003 · Brick 2 x 2')),
          findsOneWidget);
      expect(inCard('det-2', find.text('Aceptada: 3001 · Brick 2 x 4')),
          findsOneWidget);
      expect(inCard('det-3', find.text('Aceptada: 3001 · Brick 2 x 4')),
          findsOneWidget);
      expect(inCard('det-4', find.text('Rechazada')), findsOneWidget);
      expect(inCard('det-5', find.text('Corregida: 3023 · Plate 1 x 2')),
          findsOneWidget);
      expect(
          inCard('det-6', find.text('Pendiente de revisión')), findsOneWidget);
      expect(
          inCard('det-7', find.text('Pendiente de revisión')), findsOneWidget);
      expect(
          find.text('Se aceptaron 2 detecciones. Todavía no se agregaron '
              'piezas a tu inventario.'),
          findsOneWidget);
      expect(acceptAll(tester, 0).onPressed, isNull);
      // Success needs no re-read.
      expect(repository.loadCalls, ['scan-mixed']);
    });

    testWidgets('cancelling the confirmation sends nothing', (tester) async {
      final repository = mixedScan();
      await pumpReview(tester,
          scanId: 'scan-mixed',
          repository: repository,
          auth: FakeAuthUserSource(userA));

      await tester.tap(find.text('Aceptar todas (2)'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(TextButton, 'Cancelar'));
      await tester.pumpAndSettle();

      expect(repository.reviewCalls, isEmpty);
      expect(acceptAll(tester, 2).onPressed, isNotNull);
    });

    testWidgets('disabled with nothing to accept; hidden when not editable',
        (tester) async {
      final repository = FakeScanRepository();
      repository.serverCreate(CreateCall('scan-unknown', 'model-aedifica-11',
          'camera', sixPredictions.skip(3).toList()));
      repository.serverCreate(CreateCall(
          'scan-cancelled', 'model-aedifica-11', 'camera', sixPredictions));
      repository.stored['scan-cancelled'] =
          withScan(repository.stored['scan-cancelled']!, status: 'cancelled');

      await pumpReview(tester,
          scanId: 'scan-unknown',
          repository: repository,
          auth: FakeAuthUserSource(userA));
      expect(acceptAll(tester, 0).onPressed, isNull);

      await pumpReview(tester,
          scanId: 'scan-cancelled',
          repository: repository,
          auth: FakeAuthUserSource(userA));
      expect(find.textContaining('Aceptar todas'), findsNothing);
      expect(repository.reviewCalls, isEmpty);
    });

    testWidgets(
        'stays busy for the whole batch: one batch, no other writes, '
        'no leaving', (tester) async {
      final repository = mixedScan();
      final pending = <Completer<void>>[];
      repository.reviewHandler = (call) {
        final completer = Completer<void>();
        pending.add(completer);
        return completer.future.then((_) => repository.serverReview(call));
      };
      await pumpReview(tester,
          scanId: 'scan-mixed',
          repository: repository,
          auth: FakeAuthUserSource(userA));
      final route = reviewRoute(tester);

      await confirmAcceptAll(tester, 2);
      expect(repository.reviewCalls, hasLength(1));
      expect(find.text('Aceptando 1 de 2…'), findsOneWidget);
      expect(find.textContaining('Aceptar todas ('), findsNothing);
      expect(button(tester, cardButton('det-6', 'Rechazar')).onPressed, isNull);
      expect(button(tester, cardButton('det-2', 'Aceptar')).onPressed, isNull);
      expect(
          tester
              .widget<TextButton>(
                  find.widgetWithText(TextButton, 'Cancelar escaneo'))
              .onPressed,
          isNull);

      await tester.tap(cardButton('det-6', 'Rechazar'), warnIfMissed: false);
      await tester.pageBack();
      await tester.pump();
      expect(route.isCurrent, isTrue);
      expect(find.text('Espera a que termine la operación.'), findsOneWidget);
      expect(repository.reviewCalls, hasLength(1));

      // Between the two writes the screen is still busy.
      pending[0].complete();
      await tester.pump();
      expect(repository.reviewCalls, hasLength(2));
      expect(find.text('Aceptando 2 de 2…'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(route.isCurrent, isTrue);

      pending[1].complete();
      await tester.pumpAndSettle();
      expect(repository.reviewCalls, hasLength(2));
      expect(find.textContaining('Se aceptaron 2 detecciones'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('base'), findsOneWidget);
    });

    test('a second call while a batch runs does nothing', () async {
      final repository = mixedScan();
      final controller = ScanReviewController(
        repository: repository,
        authUserSource: FakeAuthUserSource(userA),
        scanId: 'scan-mixed',
      )..start();
      addTearDown(controller.dispose);
      await pumpEventQueue();
      expect(controller.canAcceptAll, isTrue);

      final first = controller.acceptAllRecognised();
      final second = controller.acceptAllRecognised();
      await Future.wait([first, second]);

      expect(
          repository.reviewCalls.map((c) => c.detectionId), ['det-1', 'det-2']);
      expect(controller.isBusy, isFalse);
    });

    testWidgets('a failure stops the batch, keeps what was saved and re-reads',
        (tester) async {
      final repository = sixScan();
      repository.reviewHandler = (call) async {
        if (call.detectionId == 'det-2') {
          throw const ScanWriteException(ScanWriteFailure.uncertain);
        }
        repository.serverReview(call);
      };
      await pumpReview(tester,
          scanId: 'scan-six',
          repository: repository,
          auth: FakeAuthUserSource(userA));

      await confirmAcceptAll(tester, 3);
      await tester.pumpAndSettle();

      expect(
          repository.reviewCalls.map((c) => c.detectionId), ['det-1', 'det-2']);
      expect(repository.loadCalls, ['scan-six', 'scan-six']);
      expect(inCard('det-1', find.text('Aceptada: 3003 · Brick 2 x 2')),
          findsOneWidget);
      expect(
          inCard('det-2', find.text('Pendiente de revisión')), findsOneWidget);
      expect(
          inCard('det-3', find.text('Pendiente de revisión')), findsOneWidget);
      expect(find.textContaining('se guardaron 1 de 3'), findsOneWidget);
      expect(find.textContaining('pudo quedar aplicada solo en parte'),
          findsOneWidget);
      expect(find.textContaining('Se aceptaron'), findsNothing);

      await tester.pump(const Duration(seconds: 5));
      expect(repository.reviewCalls, hasLength(2), reason: 'no auto retry');
      expect(acceptAll(tester, 2).onPressed, isNotNull);
    });

    testWidgets('zero affected rows also stops the batch', (tester) async {
      final repository = sixScan();
      repository.reviewHandler = (call) async {
        if (call.detectionId == 'det-2') {
          // The scan stopped being pending elsewhere.
          repository.stored['scan-six'] =
              withScan(repository.stored['scan-six']!, status: 'cancelled');
        }
        repository.serverReview(call);
      };
      await pumpReview(tester,
          scanId: 'scan-six',
          repository: repository,
          auth: FakeAuthUserSource(userA));

      await confirmAcceptAll(tester, 3);
      await tester.pumpAndSettle();

      expect(repository.reviewCalls, hasLength(2));
      expect(find.textContaining('ya no admitía cambios'), findsOneWidget);
      expect(find.textContaining('ya no está pendiente de revisión'),
          findsOneWidget);
      expect(find.textContaining('Aceptar todas'), findsNothing);
    });

    testWidgets('if the re-read fails too, both are shown with a reload',
        (tester) async {
      final repository = sixScan();
      repository.reviewHandler = (call) async {
        if (call.detectionId == 'det-2') {
          throw const ScanWriteException(ScanWriteFailure.rejected);
        }
        repository.serverReview(call);
      };
      await pumpReview(tester,
          scanId: 'scan-six',
          repository: repository,
          auth: FakeAuthUserSource(userA));
      repository.loadHandler = (scanId) async => throw Exception('offline');

      await confirmAcceptAll(tester, 3);
      await tester.pumpAndSettle();

      expect(find.textContaining('se guardaron 1 de 3'), findsOneWidget);
      expect(find.textContaining('no se pudieron cargar sus detecciones'),
          findsOneWidget);
      expect(find.textContaining('offline'), findsNothing);

      repository.loadHandler = null;
      await tester.tap(find.widgetWithText(ElevatedButton, 'Reintentar'));
      await tester.pumpAndSettle();
      expect(inCard('det-1', find.text('Aceptada: 3003 · Brick 2 x 2')),
          findsOneWidget);
      expect(repository.reviewCalls, hasLength(2));
    });

    testWidgets('a session change during the batch stops further writes',
        (tester) async {
      final repository = mixedScan();
      final first = Completer<void>();
      repository.reviewHandler =
          (call) => first.future.then((_) => repository.serverReview(call));
      final auth = FakeAuthUserSource(userA);
      await pumpReview(tester,
          scanId: 'scan-mixed', repository: repository, auth: auth);

      await confirmAcceptAll(tester, 2);
      expect(repository.reviewCalls, hasLength(1));

      auth.emit(userB);
      await tester.pump();
      expect(find.textContaining('La sesión cambió'), findsOneWidget);

      first.complete();
      await tester.pumpAndSettle();
      expect(repository.reviewCalls, hasLength(1));
      expect(repository.loadCalls, ['scan-mixed']);
      expect(find.textContaining('La sesión cambió'), findsOneWidget);
      expect(find.textContaining('Etiqueta'), findsNothing);
    });

    testWidgets('an unexpected error still frees the screen', (tester) async {
      final repository = mixedScan();
      repository.reviewHandler = (call) async => throw StateError('boom');
      await pumpReview(tester,
          scanId: 'scan-mixed',
          repository: repository,
          auth: FakeAuthUserSource(userA));

      await confirmAcceptAll(tester, 2);
      await tester.pumpAndSettle();

      expect(repository.reviewCalls, hasLength(1));
      expect(find.textContaining('se guardaron 0 de 2'), findsOneWidget);
      expect(find.textContaining('boom'), findsNothing);
      expect(repository.loadCalls, hasLength(2));

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('base'), findsOneWidget);
    });
  });

  group('Box labels', () {
    ScanDetection detection({
      DetectionReviewStatus status = DetectionReviewStatus.pending,
      String? predicted,
      String? predictedName,
      String? resolved,
      String? resolvedName,
    }) =>
        ScanDetection(
          id: 'd',
          classId: 0,
          rawClass: '3003',
          confidence: 0.9,
          bboxX: 0.5,
          bboxY: 0.5,
          bboxWidth: 0.1,
          bboxHeight: 0.1,
          predictedPartNumber: predicted,
          predictedPartName: predictedName,
          reviewStatus: status,
          resolvedPartNumber: resolved,
          resolvedPartName: resolvedName,
        );

    test('uses the reviewed or predicted part, with fallbacks', () {
      expect(
          detectionBoxLabel(
              1, detection(predicted: '3003', predictedName: 'Brick 2 x 2')),
          '1 - Brick 2 x 2');
      expect(
          detectionBoxLabel(
              2,
              detection(
                  status: DetectionReviewStatus.accepted,
                  predicted: '3003',
                  predictedName: 'Brick 2 x 2',
                  resolved: '3003',
                  resolvedName: 'Brick 2 x 2')),
          '2 - Brick 2 x 2');
      expect(
          detectionBoxLabel(
              3,
              detection(
                  status: DetectionReviewStatus.corrected,
                  predicted: '3003',
                  predictedName: 'Brick 2 x 2',
                  resolved: '3023',
                  resolvedName: 'Plate 1 x 2')),
          '3 - Plate 1 x 2');
      // Rejected keeps its prediction (the colour says it was rejected).
      expect(
          detectionBoxLabel(
              4,
              detection(
                  status: DetectionReviewStatus.rejected,
                  predicted: '3001',
                  predictedName: 'Brick 2 x 4')),
          '4 - Brick 2 x 4');
      // Part number without a catalog name.
      expect(detectionBoxLabel(5, detection(predicted: '3001')), '5 - 3001');
      expect(
          detectionBoxLabel(
              6,
              detection(
                  status: DetectionReviewStatus.corrected,
                  resolved: '3023',
                  resolvedName: '  ')),
          '6 - 3023');
      // No recognised part; raw_class ("3003") is never used.
      expect(detectionBoxLabel(7, detection()), '7 - No reconocida');
      expect(
          detectionBoxLabel(
              8, detection(status: DetectionReviewStatus.rejected)),
          '8 - No reconocida');
    });

    testWidgets('boxes show part names and update right after a correction',
        (tester) async {
      final repository = FakeScanRepository();
      final inventory = FakeInventoryRepository();
      await pumpReview(tester,
          draft:
              draftFor(image: MemoryImage(Uint8List.fromList(kTransparentPng))),
          repository: repository,
          inventory: inventory,
          auth: FakeAuthUserSource(userA));

      Finder boxText(int number, String text) => find.descendant(
            of: find.byKey(ValueKey('scan-label-$number')),
            matching: find.text(text),
          );

      expect(boxText(1, '1 - Brick 2 x 2'), findsOneWidget);
      expect(boxText(2, '2 - Brick 2 x 4'), findsOneWidget);
      expect(boxText(4, '4 - No reconocida'), findsOneWidget);
      expect(boxText(5, '5 - No reconocida'), findsOneWidget);

      await tester.tap(cardButton('det-4', 'Corregir'));
      await tester.pumpAndSettle();
      await tester.enterText(find.byType(TextField), '3023');
      await tester.pump();
      await tester.tap(find.text('Pieza 3023'));
      await tester.pumpAndSettle();
      expect(boxText(4, '4 - Plate 1 x 2'), findsOneWidget);

      await tester.tap(cardButton('det-1', 'Rechazar'));
      await tester.pumpAndSettle();
      expect(boxText(1, '1 - Brick 2 x 2'), findsOneWidget);
    });

    testWidgets(
        'a label wider than a tiny box is shown whole, outside the box and '
        'inside the photo', (tester) async {
      final repository = FakeScanRepository();
      await pumpReview(tester,
          draft: draftFor(
            image: MemoryImage(Uint8List.fromList(kTransparentPng)),
            predictions: const [
              DetectorPrediction(
                  classId: 0,
                  rawClass: '3003',
                  confidence: 0.9,
                  bboxX: 0.5,
                  bboxY: 0.5,
                  bboxWidth: 0.004,
                  bboxHeight: 0.003),
              // Touching the top-right corner of the photo.
              DetectorPrediction(
                  classId: 0,
                  rawClass: '3003',
                  confidence: 0.9,
                  bboxX: 0.995,
                  bboxY: 0.004,
                  bboxWidth: 0.01,
                  bboxHeight: 0.008),
            ],
          ),
          repository: repository,
          auth: FakeAuthUserSource(userA));

      expect(tester.takeException(), isNull);
      final box = tester.getRect(find.byKey(const ValueKey('scan-box-1')));
      expect(box.width, lessThan(10));

      final labelFinder = find.byKey(const ValueKey('scan-label-1'));
      final label = tester.getRect(labelFinder);
      // Wider than the box, not clipped by it, not ellipsized, right above it.
      expect(label.width, greaterThan(box.width * 3));
      expect(
          find.descendant(
              of: find.byType(ScanImageView), matching: find.byType(ClipRect)),
          findsNothing);
      final text = tester.widget<Text>(find.descendant(
          of: labelFinder, matching: find.text('1 - Brick 2 x 2')));
      expect(text.overflow, isNot(TextOverflow.ellipsis));
      expect(label.bottom, closeTo(box.top, 0.01));
      // Left-aligned with the box unless that would leave the photo.
      expect(label.left, lessThanOrEqualTo(box.left + 0.01));
      expect(label.right, greaterThanOrEqualTo(box.right - 0.01));
      expect(find.byTooltip('1 - Brick 2 x 2'), findsOneWidget);

      // Near the top-right corner: below its box and pulled inside the photo.
      final view = tester.getRect(find.byType(ScanImageView));
      final image =
          containedImageRect(const Size(3024, 4032), Size(view.width, 360))
              .shift(view.topLeft);
      final cornerBox =
          tester.getRect(find.byKey(const ValueKey('scan-box-2')));
      final cornerLabel =
          tester.getRect(find.byKey(const ValueKey('scan-label-2')));
      expect(cornerLabel.top, closeTo(cornerBox.bottom, 0.01));
      expect(cornerLabel.right, lessThanOrEqualTo(image.right + 0.01));
      expect(cornerLabel.left, greaterThanOrEqualTo(image.left - 0.01));
    });

    group('label layout', () {
      const bounds = Rect.fromLTWH(0, 0, 200, 300);
      const size = Size(60, 14);

      test('goes above the box, aligned with its left edge', () {
        final origins = layoutDetectionLabels(
          boxes: const [Rect.fromLTWH(50, 100, 10, 10)],
          labelSizes: const [size],
          bounds: bounds,
        );
        expect(origins.single, const Offset(50, 86));
      });

      test('goes below a box at the top and stays inside the bounds', () {
        final origins = layoutDetectionLabels(
          boxes: const [
            Rect.fromLTWH(10, 5, 10, 10),
            Rect.fromLTWH(185, 150, 10, 10),
            Rect.fromLTWH(-5, 150, 10, 10),
          ],
          labelSizes: const [size, size, size],
          bounds: bounds,
        );
        expect(origins[0], const Offset(10, 15));
        expect(origins[1], const Offset(140, 136));
        expect(origins[2], const Offset(0, 136));
      });

      test('nearby labels do not overlap', () {
        const boxes = [
          Rect.fromLTWH(50, 100, 10, 10),
          Rect.fromLTWH(70, 102, 10, 10),
          Rect.fromLTWH(60, 98, 10, 10),
        ];
        final origins = layoutDetectionLabels(
          boxes: boxes,
          labelSizes: const [size, size, size],
          bounds: bounds,
        );
        final rects = [for (final o in origins) o & size];
        for (var i = 0; i < rects.length; i++) {
          expect(bounds.contains(rects[i].topLeft), isTrue);
          for (var j = i + 1; j < rects.length; j++) {
            expect(rects[i].overlaps(rects[j]), isFalse,
                reason: 'labels ${i + 1} and ${j + 1}');
          }
        }
        // The first one keeps its preferred spot.
        expect(origins.first, const Offset(50, 86));
      });
    });
  });

  group('Agregar al inventario', () {
    /// scan-six fully reviewed: det-1 3003 accepted, det-2/det-3 3001
    /// accepted, det-4 corrected → 3023, det-5 corrected → 3001,
    /// det-6 rejected. Adds 3001 x3, 3003 x1, 3023 x1 (5 units, 3 parts).
    FakeScanRepository reviewedScan({bool leaveLastPending = false}) {
      final repository = FakeScanRepository();
      repository.serverCreate(CreateCall(
          'scan-six', 'model-aedifica-11', 'camera', sixPredictions));
      for (final call in [
        const ReviewCall('det-1', DetectionReviewStatus.accepted, '3003'),
        const ReviewCall('det-2', DetectionReviewStatus.accepted, '3001'),
        const ReviewCall('det-3', DetectionReviewStatus.accepted, '3001'),
        const ReviewCall('det-4', DetectionReviewStatus.corrected, '3023'),
        const ReviewCall('det-5', DetectionReviewStatus.corrected, '3001'),
        if (!leaveLastPending)
          const ReviewCall('det-6', DetectionReviewStatus.rejected, null),
      ]) {
        repository.serverReview(call);
      }
      return repository;
    }

    Finder addButton() =>
        find.widgetWithText(ElevatedButton, 'Agregar al inventario');

    Future<void> openConfirmDialog(WidgetTester tester) async {
      await tester.tap(addButton());
      await tester.pumpAndSettle();
      expect(find.widgetWithText(AlertDialog, 'Agregar al inventario'),
          findsOneWidget);
    }

    Future<void> confirmInDialog(WidgetTester tester) async {
      await openConfirmDialog(tester);
      await tester.tap(find.widgetWithText(ElevatedButton, 'Confirmar'));
      await tester.pump();
    }

    testWidgets(
        're-reads, summarises by resolved part, and cancel sends '
        'nothing', (tester) async {
      final repository = reviewedScan();
      await pumpReview(tester,
          scanId: 'scan-six',
          repository: repository,
          auth: FakeAuthUserSource(userA));
      expect(find.textContaining('toca «Agregar al inventario» y confirma'),
          findsOneWidget);

      await openConfirmDialog(tester);
      expect(repository.loadCalls, ['scan-six', 'scan-six'],
          reason: 'fresh state before the dialog');

      Finder line(String part, String label, String qty) => find.descendant(
            of: find.byKey(ValueKey('confirm-line-$part')),
            matching: find.text(label == '' ? qty : label),
          );
      expect(line('3001', '3001 · Brick 2 x 4', ''), findsOneWidget);
      expect(line('3001', '', '+3'), findsOneWidget);
      expect(line('3003', '3003 · Brick 2 x 2', ''), findsOneWidget);
      expect(line('3003', '', '+1'), findsOneWidget);
      expect(line('3023', '3023 · Plate 1 x 2', ''), findsOneWidget);
      expect(line('3023', '', '+1'), findsOneWidget);
      expect(find.text('Total: 5 piezas'), findsOneWidget);
      expect(
          find.text('1 detección rechazada no se agregará.'), findsOneWidget);

      await tester.tap(find.widgetWithText(TextButton, 'Cancelar'));
      await tester.pumpAndSettle();
      expect(repository.confirmCalls, isEmpty);
      expect(tester.widget<ElevatedButton>(addButton()).onPressed, isNotNull);
    });

    testWidgets('pending detections keep the button disabled', (tester) async {
      final repository = reviewedScan(leaveLastPending: true);
      await pumpReview(tester,
          scanId: 'scan-six',
          repository: repository,
          auth: FakeAuthUserSource(userA));

      expect(tester.widget<ElevatedButton>(addButton()).onPressed, isNull);
      expect(
          find.textContaining('Revisa la detección pendiente'), findsOneWidget);
      expect(repository.confirmCalls, isEmpty);
    });

    testWidgets('confirms, shows the result read-only and re-reads',
        (tester) async {
      final repository = reviewedScan();
      final inventory = FakeInventoryRepository();
      await pumpReview(tester,
          scanId: 'scan-six',
          repository: repository,
          inventory: inventory,
          auth: FakeAuthUserSource(userA));

      await confirmInDialog(tester);
      await tester.pumpAndSettle();

      expect(repository.confirmCalls, ['scan-six']);
      expect(repository.inventory, {'3001': 3, '3003': 1, '3023': 1});
      expect(
          find.text('Se agregaron 5 piezas a tu inventario (3 tipos de '
              'pieza).'),
          findsOneWidget);
      expect(repository.loadCalls, hasLength(3),
          reason: 'open, fresh read, read after confirming');
      expect(find.textContaining('ya está confirmado en tu inventario'),
          findsOneWidget);
      expect(addButton(), findsNothing);
      expect(find.widgetWithText(TextButton, 'Aceptar'), findsNothing);
      expect(find.widgetWithText(TextButton, 'Cancelar escaneo'), findsNothing);

      await tester.tap(find.text('Ver mi inventario'));
      await tester.pump();
      await tester.pump(const Duration(milliseconds: 500));
      expect(find.text('Mi inventario'), findsOneWidget);
      expect(inventory.calls, [userA]);
      // (Rows would load catalog images from the network; empty is enough
      // to show the existing screen read the inventory.)
      inventory.pending.single.complete(const []);
      await tester.pumpAndSettle();
      expect(find.text('Tu inventario está vacío.'), findsOneWidget);
    });

    testWidgets('one confirmation at a time; everything else waits',
        (tester) async {
      final repository = reviewedScan();
      final pending = Completer<ConfirmScanResult>();
      repository.confirmHandler = (scanId) => pending.future;
      await pumpReview(tester,
          scanId: 'scan-six',
          repository: repository,
          auth: FakeAuthUserSource(userA));
      final route = reviewRoute(tester);

      await confirmInDialog(tester);
      expect(repository.confirmCalls, hasLength(1));
      expect(find.text('Agregando al inventario…'), findsOneWidget);
      expect(addButton(), findsNothing);
      expect(button(tester, cardButton('det-6', 'Aceptar')).onPressed, isNull);
      expect(button(tester, cardButton('det-1', 'Rechazar')).onPressed, isNull);
      expect(
          tester
              .widget<TextButton>(
                  find.widgetWithText(TextButton, 'Cancelar escaneo'))
              .onPressed,
          isNull);

      await tester.tap(cardButton('det-1', 'Rechazar'), warnIfMissed: false);
      await tester.pageBack();
      await tester.pump();
      expect(route.isCurrent, isTrue);
      expect(find.text('Espera a que termine la operación.'), findsOneWidget);
      await tester.binding.handlePopRoute();
      await tester.pump();
      expect(route.isCurrent, isTrue);
      expect(repository.reviewCalls, isEmpty);
      expect(repository.confirmCalls, hasLength(1));

      pending.complete(repository.serverConfirm('scan-six'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Se agregaron 5 piezas'), findsOneWidget);

      await tester.pageBack();
      await tester.pumpAndSettle();
      expect(find.text('base'), findsOneWidget);
    });

    test('a second confirm while one is in flight does nothing', () async {
      final repository = reviewedScan();
      final pending = Completer<ConfirmScanResult>();
      repository.confirmHandler = (scanId) => pending.future;
      final controller = ScanReviewController(
        repository: repository,
        authUserSource: FakeAuthUserSource(userA),
        scanId: 'scan-six',
      )..start();
      addTearDown(controller.dispose);
      await pumpEventQueue();

      final first = controller.confirm();
      final second = controller.confirm();
      expect(controller.isBusy, isTrue);
      pending.complete(repository.serverConfirm('scan-six'));
      await Future.wait([first, second]);

      expect(repository.confirmCalls, ['scan-six']);
      expect(controller.isBusy, isFalse);
      expect(controller.confirmation!.totalQuantityAdded, 5);
    });

    test(
        'a late confirmation answer leaves nothing behind for the new '
        'session', () async {
      final repository = reviewedScan();
      final pending = Completer<ConfirmScanResult>();
      repository.confirmHandler = (scanId) => pending.future;
      final auth = FakeAuthUserSource(userA);
      final controller = ScanReviewController(
        repository: repository,
        authUserSource: auth,
        scanId: 'scan-six',
      )..start();
      addTearDown(controller.dispose);
      await pumpEventQueue();

      final confirming = controller.confirm();
      auth.emit(userB);
      await pumpEventQueue();
      expect(controller.status, ScanReviewStatus.discarded);
      expect(controller.isBusy, isFalse);

      pending.complete(repository.serverConfirm('scan-six'));
      await confirming;

      expect(controller.confirmation, isNull);
      expect(controller.scan, isNull);
      expect(controller.status, ScanReviewStatus.discarded);
      expect(repository.loadCalls, ['scan-six']);
    });

    testWidgets('already confirmed is reported without adding again',
        (tester) async {
      final repository = reviewedScan();
      // Another device confirmed the scan right before this request: the
      // simulated server really is confirmed with its movements applied,
      // and answers this call through its idempotent path.
      repository.confirmHandler = (scanId) async {
        final first = repository.serverConfirm(scanId);
        expect(first.alreadyConfirmed, isFalse);
        return repository.serverConfirm(scanId);
      };
      await pumpReview(tester,
          scanId: 'scan-six',
          repository: repository,
          auth: FakeAuthUserSource(userA));

      await confirmInDialog(tester);
      await tester.pumpAndSettle();

      expect(
          find.text('Este escaneo ya estaba aplicado a tu inventario. No se '
              'agregaron piezas de nuevo.'),
          findsOneWidget);
      expect(find.textContaining('Se agregaron'), findsNothing);
      expect(repository.stored['scan-six']!.status, 'confirmed');
      // Read-only after the re-read, and nothing applied twice.
      expect(find.textContaining('ya está confirmado en tu inventario'),
          findsOneWidget);
      expect(addButton(), findsNothing);
      expect(find.widgetWithText(TextButton, 'Aceptar'), findsNothing);
      expect(find.text('Ver mi inventario'), findsOneWidget);
      expect(repository.ledger['scan-six'], {'3003': 1, '3001': 3, '3023': 1});
      expect(repository.inventory, {'3001': 3, '3003': 1, '3023': 1});
      expect(repository.confirmCalls, ['scan-six']);
    });

    testWidgets(
        'a network failure is uncertain; the manual retry reuses the '
        'scan id', (tester) async {
      final repository = reviewedScan();
      var attempts = 0;
      repository.confirmHandler = (scanId) async {
        attempts++;
        if (attempts == 1) {
          throw const ScanWriteException(ScanWriteFailure.uncertain);
        }
        return repository.serverConfirm(scanId);
      };
      await pumpReview(tester,
          scanId: 'scan-six',
          repository: repository,
          auth: FakeAuthUserSource(userA));

      await confirmInDialog(tester);
      await tester.pumpAndSettle();
      expect(find.textContaining('es posible que ya se hayan aplicado'),
          findsOneWidget);
      expect(find.text('Comprobar estado'), findsOneWidget);
      await tester.pump(const Duration(seconds: 5));
      expect(repository.confirmCalls, hasLength(1), reason: 'no auto retry');

      await tester.tap(find.widgetWithText(TextButton, 'Reintentar'));
      await tester.pumpAndSettle();
      await tester.tap(find.widgetWithText(ElevatedButton, 'Confirmar'));
      await tester.pumpAndSettle();

      expect(repository.confirmCalls, ['scan-six', 'scan-six']);
      expect(find.textContaining('Se agregaron 5 piezas'), findsOneWidget);
      expect(repository.inventory, {'3001': 3, '3003': 1, '3023': 1});
    });

    testWidgets(
        'an uncertain failure that did apply shows up on «Comprobar '
        'estado» and is not resent', (tester) async {
      final repository = reviewedScan();
      repository.confirmHandler = (scanId) async {
        repository.serverConfirm(scanId); // applied on the server...
        throw const ScanWriteException(ScanWriteFailure.uncertain); // ...lost
      };
      await pumpReview(tester,
          scanId: 'scan-six',
          repository: repository,
          auth: FakeAuthUserSource(userA));

      await confirmInDialog(tester);
      await tester.pumpAndSettle();
      expect(find.textContaining('es posible que ya se hayan aplicado'),
          findsOneWidget);
      await tester.tap(find.text('Comprobar estado'));
      await tester.pumpAndSettle();

      // The re-read settles it: confirmed, read-only, no recovery actions.
      expect(find.textContaining('ya está confirmado en tu inventario'),
          findsOneWidget);
      expect(find.textContaining('es posible que ya se hayan aplicado'),
          findsNothing);
      expect(find.text('Comprobar estado'), findsNothing);
      expect(find.widgetWithText(TextButton, 'Reintentar'), findsNothing);
      expect(find.text('Ver mi inventario'), findsOneWidget);
      // No quantities are invented without the RPC answer.
      expect(find.textContaining('Se agregaron'), findsNothing);
      expect(addButton(), findsNothing);
      expect(find.widgetWithText(TextButton, 'Aceptar'), findsNothing);
      expect(find.widgetWithText(TextButton, 'Corregir'), findsNothing);
      expect(find.widgetWithText(TextButton, 'Rechazar'), findsNothing);
      expect(repository.confirmCalls, hasLength(1));
      expect(repository.inventory, {'3001': 3, '3003': 1, '3023': 1});
    });

    testWidgets(
        '«Reintentar» that finds the scan already confirmed does not send '
        'it again', (tester) async {
      final repository = reviewedScan();
      repository.confirmHandler = (scanId) async {
        repository.serverConfirm(scanId); // applied on the server...
        throw const ScanWriteException(ScanWriteFailure.uncertain); // ...lost
      };
      await pumpReview(tester,
          scanId: 'scan-six',
          repository: repository,
          auth: FakeAuthUserSource(userA));

      await confirmInDialog(tester);
      await tester.pumpAndSettle();
      final readsBefore = repository.loadCalls.length;

      await tester.tap(find.widgetWithText(TextButton, 'Reintentar'));
      await tester.pumpAndSettle();

      expect(repository.loadCalls, hasLength(readsBefore + 1),
          reason: 'the fresh read before the dialog');
      expect(find.widgetWithText(AlertDialog, 'Agregar al inventario'),
          findsNothing);
      expect(repository.confirmCalls, hasLength(1));
      expect(find.textContaining('ya está confirmado en tu inventario'),
          findsOneWidget);
      expect(find.textContaining('es posible que ya se hayan aplicado'),
          findsNothing);
      expect(find.text('Comprobar estado'), findsNothing);
      expect(find.text('Ver mi inventario'), findsOneWidget);
      expect(find.widgetWithText(TextButton, 'Aceptar'), findsNothing);
      expect(repository.inventory, {'3001': 3, '3003': 1, '3023': 1});
    });

    testWidgets(
        'if the re-read fails, the uncertainty stays and can be '
        'recovered', (tester) async {
      final repository = reviewedScan();
      repository.confirmHandler = (scanId) async {
        repository.serverConfirm(scanId);
        throw const ScanWriteException(ScanWriteFailure.uncertain);
      };
      await pumpReview(tester,
          scanId: 'scan-six',
          repository: repository,
          auth: FakeAuthUserSource(userA));
      await confirmInDialog(tester);
      await tester.pumpAndSettle();

      repository.loadHandler = (id) async => throw Exception('offline');
      await tester.tap(find.text('Comprobar estado'));
      await tester.pumpAndSettle();
      expect(find.textContaining('es posible que ya se hayan aplicado'),
          findsOneWidget);
      expect(find.textContaining('no se pudieron cargar sus detecciones'),
          findsOneWidget);

      repository.loadHandler = null;
      await tester.tap(find.widgetWithText(ElevatedButton, 'Reintentar'));
      await tester.pumpAndSettle();
      expect(find.textContaining('ya está confirmado en tu inventario'),
          findsOneWidget);
      expect(find.textContaining('es posible que ya se hayan aplicado'),
          findsNothing);
      expect(find.text('Ver mi inventario'), findsOneWidget);
      expect(repository.confirmCalls, hasLength(1));
    });

    testWidgets(
        'a valid confirmation followed by a failed re-read is still '
        'shown as confirmed', (tester) async {
      final repository = reviewedScan();
      await pumpReview(tester,
          scanId: 'scan-six',
          repository: repository,
          auth: FakeAuthUserSource(userA));
      repository.confirmHandler = (scanId) async {
        final result = repository.serverConfirm(scanId);
        repository.loadHandler = (id) async => throw Exception('offline');
        return result;
      };

      await confirmInDialog(tester);
      await tester.pumpAndSettle();

      expect(find.textContaining('Se agregaron 5 piezas'), findsOneWidget);
      expect(find.textContaining('no se pudieron cargar sus detecciones'),
          findsOneWidget);
      expect(find.textContaining('No se pudo agregar'), findsNothing);
      expect(find.textContaining('offline'), findsNothing);

      repository.loadHandler = null;
      await tester.tap(find.widgetWithText(ElevatedButton, 'Reintentar'));
      await tester.pumpAndSettle();
      expect(find.textContaining('ya está confirmado en tu inventario'),
          findsOneWidget);
      expect(repository.confirmCalls, hasLength(1));
    });

    testWidgets(
        'server says detections are still pending: nothing added, '
        'state re-read', (tester) async {
      final repository = reviewedScan();
      repository.confirmHandler = (scanId) async =>
          throw const ScanWriteException(ScanWriteFailure.pendingDetections);
      await pumpReview(tester,
          scanId: 'scan-six',
          repository: repository,
          auth: FakeAuthUserSource(userA));

      await confirmInDialog(tester);
      await tester.pumpAndSettle();
      expect(find.textContaining('aún hay detecciones pendientes'),
          findsOneWidget);
      expect(repository.loadCalls, hasLength(3));
      expect(repository.inventory, isEmpty);
    });

    testWidgets('a session change drops the late answer', (tester) async {
      final repository = reviewedScan();
      final pending = Completer<ConfirmScanResult>();
      repository.confirmHandler = (scanId) => pending.future;
      final auth = FakeAuthUserSource(userA);
      await pumpReview(tester,
          scanId: 'scan-six', repository: repository, auth: auth);

      await confirmInDialog(tester);
      auth.emit(userB);
      await tester.pump();
      expect(find.textContaining('La sesión cambió'), findsOneWidget);

      pending.complete(repository.serverConfirm('scan-six'));
      await tester.pumpAndSettle();
      expect(find.textContaining('Se agregaron'), findsNothing);
      expect(find.textContaining('La sesión cambió'), findsOneWidget);
      expect(repository.loadCalls, hasLength(2),
          reason: 'no re-read for the old session');
      expect(repository.confirmCalls, hasLength(1));
    });

    testWidgets('an all-rejected scan closes without adding pieces',
        (tester) async {
      final repository = FakeScanRepository();
      repository.serverCreate(CreateCall('scan-rejected', 'model-aedifica-11',
          'camera', sixPredictions.take(2).toList()));
      repository.serverReview(
          const ReviewCall('det-1', DetectionReviewStatus.rejected, null));
      repository.serverReview(
          const ReviewCall('det-2', DetectionReviewStatus.rejected, null));
      await pumpReview(tester,
          scanId: 'scan-rejected',
          repository: repository,
          auth: FakeAuthUserSource(userA));

      await openConfirmDialog(tester);
      expect(
          find.textContaining('se cerrará sin agregar piezas'), findsOneWidget);
      expect(find.text('2 detecciones rechazadas no se agregarán.'),
          findsOneWidget);
      await tester.tap(find.widgetWithText(ElevatedButton, 'Confirmar'));
      await tester.pumpAndSettle();

      expect(repository.confirmCalls, ['scan-rejected']);
      expect(
          find.text('El escaneo se cerró sin agregar piezas a tu '
              'inventario.'),
          findsOneWidget);
      expect(repository.inventory, isEmpty);
    });

    testWidgets(
        'confirmed scans leave the pending list; the inventory '
        're-reads on return', (tester) async {
      final repository = reviewedScan();
      final inventory = FakeInventoryRepository();
      await tester.pumpWidget(MaterialApp(
        home: InventoryPage(
          repository: inventory,
          authUserSource: FakeAuthUserSource(userA),
          partImageBuilder: (context, path) => const Icon(Icons.extension),
          scanRepository: repository,
        ),
      ));
      inventory.pending.single.complete(const []);
      await tester.pumpAndSettle();

      tester.view.physicalSize = const Size(900, 3200);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.reset);

      await tester.tap(find.byTooltip('Escaneos pendientes'));
      await tester.pumpAndSettle();
      await tester.tap(find.text('6 detecciones'));
      await tester.pumpAndSettle();
      await confirmInDialog(tester);
      await tester.pumpAndSettle();
      expect(find.textContaining('Se agregaron 5 piezas'), findsOneWidget);

      await tester.pageBack(); // back to the pending list
      await tester.pumpAndSettle();
      expect(find.text('No tienes escaneos pendientes de revisión.'),
          findsOneWidget);

      await tester.pageBack(); // back to «Mi inventario»
      await tester.pump();
      expect(inventory.calls, [userA, userA]);
      inventory.pending.last.complete(const [
        InventoryItem(
            partNumber: '3001',
            quantity: 3,
            name: 'Brick 2 x 4',
            imagePath: null),
      ]);
      await tester.pumpAndSettle();
      expect(find.text('×3'), findsOneWidget);
    });

    testWidgets('over HTTP, the only confirmation write is the RPC',
        (tester) async {
      final requests = <http.Request>[];
      var status = 'pending_review';
      var confirmAttempts = 0;
      final client = (await tester.runAsync(() async => SupabaseClient(
            'https://example.supabase.co',
            'test-publishable-key',
            authOptions: const AuthClientOptions(autoRefreshToken: false),
            httpClient: MockClient((request) async {
              requests.add(request);
              http.Response json(Object body) => http.Response(
                    jsonEncode(body),
                    200,
                    headers: {'content-type': 'application/json'},
                    request: request,
                  );
              switch ('${request.method} ${request.url.path}') {
                case 'GET /rest/v1/scans':
                  return json([
                    {
                      'id': 'scan-http',
                      'source': 'camera',
                      'status': status,
                      'created_at': '2026-10-05T12:00:00+00:00',
                    }
                  ]);
                case 'GET /rest/v1/detections':
                  return json([
                    for (final (id, part, review) in [
                      ('det-1', '3003', 'accepted'),
                      ('det-2', '3001', 'accepted'),
                      ('det-3', null, 'rejected'),
                    ])
                      {
                        'id': id,
                        'class_id': 0,
                        'raw_class': '3003',
                        'confidence': 0.9,
                        'bbox_x': 0.5,
                        'bbox_y': 0.5,
                        'bbox_width': 0.1,
                        'bbox_height': 0.1,
                        'predicted_part_number': part,
                        'resolved_part_number': part,
                        'review_status': review,
                        'predicted': null,
                        'resolved': null,
                      }
                  ]);
                case 'POST /rest/v1/rpc/confirm_scan':
                  confirmAttempts++;
                  // First answer is malformed (nothing applied yet).
                  if (confirmAttempts == 1) return json(<String, Object>{});
                  status = 'confirmed';
                  return json([
                    {
                      'confirmed_scan_id': 'scan-http',
                      'applied_transaction_count': 2,
                      'total_quantity_added': 2,
                      'already_confirmed': false,
                    }
                  ]);
              }
              return http.Response('{"message":"unexpected"}', 404,
                  request: request);
            }),
          )))!;

      try {
        await pumpReview(tester,
            scanId: 'scan-http',
            repository: ScanRepository(client: client),
            auth: FakeAuthUserSource(userA));

        await confirmInDialog(tester);
        await tester.pumpAndSettle();
        expect(find.textContaining('es posible que ya se hayan aplicado'),
            findsOneWidget);

        await tester.tap(find.widgetWithText(TextButton, 'Reintentar'));
        await tester.pumpAndSettle();
        await tester.tap(find.widgetWithText(ElevatedButton, 'Confirmar'));
        await tester.pumpAndSettle();
        expect(find.textContaining('Se agregaron 2 piezas'), findsOneWidget);

        final writes = requests.where((r) => r.method != 'GET').toList();
        expect(writes.map((r) => '${r.method} ${r.url.path}'), [
          'POST /rest/v1/rpc/confirm_scan',
          'POST /rest/v1/rpc/confirm_scan',
        ]);
        for (final write in writes) {
          expect(jsonDecode(write.body), {'p_scan_id': 'scan-http'});
        }
        for (final request in requests) {
          expect(request.url.path, isNot(contains('user_inventory')));
          expect(request.url.path, isNot(contains('inventory_transactions')));
          expect(request.url.path, isNot(contains('adjust_inventory')));
        }
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(client.dispose);
      }
    });
  });

  group('Malformed create_scan answer', () {
    /// A real ScanRepository over an in-memory server whose create_scan
    /// answers come from [createAnswers], one per call.
    Future<(SupabaseClient, List<http.Request>)> serverWith(
      WidgetTester tester,
      List<Object Function(Map<String, dynamic> body)> createAnswers,
    ) async {
      final requests = <http.Request>[];
      var createIndex = 0;
      var stored = <Map<String, dynamic>>[];
      final client = (await tester.runAsync(() async => SupabaseClient(
            'https://example.supabase.co',
            'test-publishable-key',
            authOptions: const AuthClientOptions(autoRefreshToken: false),
            httpClient: MockClient((request) async {
              requests.add(request);
              http.Response json(Object body) => http.Response(
                    jsonEncode(body),
                    200,
                    headers: {'content-type': 'application/json'},
                    request: request,
                  );
              switch ('${request.method} ${request.url.path}') {
                case 'GET /rest/v1/detector_models':
                  return json([
                    {'id': 'model-uuid', 'is_active': true}
                  ]);
                case 'POST /rest/v1/rpc/create_scan':
                  final body = jsonDecode(request.body) as Map<String, dynamic>;
                  stored = (body['p_detections'] as List<dynamic>)
                      .cast<Map<String, dynamic>>();
                  return json(createAnswers[createIndex++](body));
                case 'GET /rest/v1/scans':
                  return json([
                    {
                      'id': request.url.queryParameters['id']!.substring(3),
                      'source': 'camera',
                      'status': 'pending_review',
                      'created_at': '2026-10-05T12:00:00+00:00',
                    }
                  ]);
                case 'GET /rest/v1/detections':
                  return json([
                    for (var i = 0; i < stored.length; i++)
                      {
                        'id': 'det-${i + 1}',
                        ...stored[i],
                        'predicted_part_number': null,
                        'resolved_part_number': null,
                        'review_status': 'pending',
                        'predicted': null,
                        'resolved': null,
                      }
                  ]);
              }
              return http.Response('{"message":"unexpected"}', 404,
                  request: request);
            }),
          )))!;
      return (client, requests);
    }

    Object emptyObject(Map<String, dynamic> body) => <String, Object>{};
    Object validRow(Map<String, dynamic> body) => [
          {
            'saved_scan_id': body['p_scan_id'],
            'saved_detection_count':
                (body['p_detections'] as List<dynamic>).length,
            'already_created': false,
          }
        ];

    testWidgets('shows an uncertain result and lets the user leave',
        (tester) async {
      final (client, requests) = await serverWith(tester, [emptyObject]);
      try {
        await pumpReview(tester,
            draft: draftFor(),
            repository: ScanRepository(client: client),
            auth: FakeAuthUserSource(userA));

        expect(
            find.textContaining('No pudimos confirmar si el escaneo se guardó'),
            findsOneWidget);
        expect(find.byType(CircularProgressIndicator), findsNothing);
        expect(
            find.widgetWithText(ElevatedButton, 'Reintentar'), findsOneWidget);
        expect(requests.where((r) => r.url.path == '/rest/v1/rpc/create_scan'),
            hasLength(1));

        await tester.pageBack();
        await tester.pumpAndSettle();
        expect(find.text('base'), findsOneWidget);
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(client.dispose);
      }
    });

    testWidgets(
        'the manual retry resends the same id and payload, then '
        'loads the rows', (tester) async {
      final (client, requests) =
          await serverWith(tester, [emptyObject, validRow]);
      try {
        final draft = draftFor();
        await pumpReview(tester,
            draft: draft,
            repository: ScanRepository(client: client),
            auth: FakeAuthUserSource(userA));
        await tester.pump(const Duration(seconds: 5));
        final creates = requests
            .where((r) => r.url.path == '/rest/v1/rpc/create_scan')
            .toList();
        expect(creates, hasLength(1), reason: 'no automatic retry');

        await tester.tap(find.widgetWithText(ElevatedButton, 'Reintentar'));
        await tester.pumpAndSettle();

        final retried = requests
            .where((r) => r.url.path == '/rest/v1/rpc/create_scan')
            .toList();
        expect(retried, hasLength(2));
        final first = jsonDecode(retried[0].body) as Map<String, dynamic>;
        final second = jsonDecode(retried[1].body) as Map<String, dynamic>;
        expect(second, first);
        expect(second['p_scan_id'], draft.scanId);
        expect(second['p_detector_model_id'], 'model-uuid');
        expect(requests.where((r) => r.url.path == '/rest/v1/detector_models'),
            hasLength(1));

        expect(find.text('6 detecciones · 6 pendientes'), findsOneWidget);
        expect(requests.map((r) => '${r.method} ${r.url.path}').skip(3), [
          'GET /rest/v1/scans',
          'GET /rest/v1/detections',
        ]);
      } finally {
        await tester.pumpWidget(const SizedBox());
        await tester.runAsync(client.dispose);
      }
    });

    testWidgets('any unexpected error while saving ends as uncertain',
        (tester) async {
      final repository = FakeScanRepository();
      var attempts = 0;
      repository.createHandler = (call) async {
        attempts++;
        if (attempts == 1) throw StateError('unexpected shape');
        return repository.serverCreate(call);
      };
      await pumpReview(tester,
          draft: draftFor(),
          repository: repository,
          auth: FakeAuthUserSource(userA));

      expect(
          find.textContaining('No pudimos confirmar si el escaneo se guardó'),
          findsOneWidget);
      expect(find.textContaining('unexpected shape'), findsNothing);

      await tester.tap(find.widgetWithText(ElevatedButton, 'Reintentar'));
      await tester.pumpAndSettle();
      expect(repository.createCalls, hasLength(2));
      expect(
          repository.createCalls[1].scanId, repository.createCalls[0].scanId);
      expect(
          repository.createCalls[1].payload, repository.createCalls[0].payload);
      expect(find.text('6 detecciones · 6 pendientes'), findsOneWidget);
    });
  });

  testWidgets('saving and reviewing never touch the inventory or confirm',
      (tester) async {
    final requests = <http.Request>[];
    final created = <Map<String, dynamic>>[];
    final client = (await tester.runAsync(() async => SupabaseClient(
          'https://example.supabase.co',
          'test-publishable-key',
          authOptions: const AuthClientOptions(autoRefreshToken: false),
          httpClient: MockClient((request) async {
            requests.add(request);
            http.Response json(Object body) => http.Response(
                  jsonEncode(body),
                  200,
                  headers: {'content-type': 'application/json'},
                  request: request,
                );
            switch ('${request.method} ${request.url.path}') {
              case 'GET /rest/v1/detector_models':
                return json([
                  {'id': 'model-uuid', 'is_active': true}
                ]);
              case 'POST /rest/v1/rpc/create_scan':
                final body = jsonDecode(request.body) as Map<String, dynamic>;
                for (final d in body['p_detections'] as List<dynamic>) {
                  created.add(d as Map<String, dynamic>);
                }
                return json([
                  {
                    'saved_scan_id': body['p_scan_id'],
                    'saved_detection_count': created.length,
                    'already_created': false,
                  }
                ]);
              case 'GET /rest/v1/scans':
                return json([
                  {
                    'id': 'scan-e2e',
                    'source': 'camera',
                    'status': 'pending_review',
                    'created_at': '2026-10-05T12:00:00+00:00',
                  }
                ]);
              case 'GET /rest/v1/detections':
                return json([
                  for (var i = 0; i < created.length; i++)
                    {
                      'id': 'det-${i + 1}',
                      ...created[i],
                      'predicted_part_number': registeredPart(
                          created[i]['class_id'] as int,
                          created[i]['raw_class'] as String),
                      'resolved_part_number': null,
                      'review_status': 'pending',
                      'predicted': null,
                      'resolved': null,
                    }
                ]);
              case 'PATCH /rest/v1/detections':
                return json([
                  {'id': request.url.queryParameters['id']!.substring(3)}
                ]);
            }
            return http.Response('{"message":"unexpected"}', 404,
                request: request);
          }),
        )))!;

    try {
      await pumpReview(tester,
          draft: draftFor(scanId: 'scan-e2e'),
          repository: ScanRepository(client: client),
          auth: FakeAuthUserSource(userA));
      expect(find.text('6 detecciones · 6 pendientes'), findsOneWidget);

      await tester.tap(cardButton('det-1', 'Aceptar'));
      await tester.pumpAndSettle();
      expect(inCard('det-1', find.textContaining('Aceptada: 3003')),
          findsOneWidget);

      expect(requests.map((r) => '${r.method} ${r.url.path}'), [
        'GET /rest/v1/detector_models',
        'POST /rest/v1/rpc/create_scan',
        'GET /rest/v1/scans',
        'GET /rest/v1/detections',
        'PATCH /rest/v1/detections',
      ]);
      for (final request in requests) {
        final path = request.url.path;
        expect(path, isNot(contains('user_inventory')));
        expect(path, isNot(contains('inventory_transactions')));
        expect(path, isNot(contains('confirm_scan')));
        expect(path, isNot(contains('adjust_inventory')));
        if (path == '/rest/v1/scans' || path == '/rest/v1/detections') {
          expect(request.method, isNot('POST'),
              reason: 'scans/detections are only created via create_scan');
        }
      }
    } finally {
      await tester.pumpWidget(const SizedBox());
      await tester.runAsync(client.dispose);
    }
  });
}
