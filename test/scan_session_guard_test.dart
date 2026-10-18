// Offline tests for ScanSessionGuard, the class CameraScreen uses to decide
// whether a quick-scan result may still be saved, and by whom.

import 'package:camera_test_app/data/detector_prediction.dart';
import 'package:camera_test_app/ui/home/scan_session_guard.dart';
import 'package:flutter_test/flutter_test.dart';

import 'support/inventory_fakes.dart';

const result = DetectorResult(
  modelId: 'aedifica/12',
  imageWidth: 3024,
  imageHeight: 4032,
  predictions: [
    DetectorPrediction(
      classId: 0,
      rawClass: '3003',
      confidence: 0.9,
      bboxX: 0.5,
      bboxY: 0.5,
      bboxWidth: 0.1,
      bboxHeight: 0.1,
    ),
  ],
);

void main() {
  late FakeAuthUserSource auth;
  late ScanSessionGuard guard;

  setUp(() {
    auth = FakeAuthUserSource('user-a');
    guard = ScanSessionGuard(authUserSource: auth)..start();
  });

  tearDown(() => guard.dispose());

  test('the same session and photo can create a draft owned by its user',
      () async {
    final ticket = guard.begin(photoGeneration: 3);
    // A token refresh (same user) does not invalidate anything.
    auth.emit('user-a');
    await pumpEventQueue();

    expect(guard.canSave(ticket, photoGeneration: 3), isTrue);
    final draft = guard.draftFor(ticket,
        photoGeneration: 3, result: result, source: 'camera');
    expect(draft, isNotNull);
    expect(draft!.ownerUserId, 'user-a');
    expect(draft.source, 'camera');
    expect(draft.result, same(result));
    expect(draft.scanId, matches(RegExp(r'^[0-9a-f-]{36}$')));
  });

  test('a result from A cannot be saved after switching to B', () async {
    final ticket = guard.begin(photoGeneration: 1);
    auth.emit('user-b');
    await pumpEventQueue();

    expect(guard.canSave(ticket, photoGeneration: 1), isFalse);
    expect(
      guard.draftFor(ticket,
          photoGeneration: 1, result: result, source: 'camera'),
      isNull,
    );
  });

  test('A → sign-out → A also invalidates the earlier result', () async {
    final ticket = guard.begin(photoGeneration: 1);
    auth.emit(null);
    await pumpEventQueue();
    auth.emit('user-a');
    await pumpEventQueue();

    expect(auth.currentUserId, 'user-a');
    expect(guard.canSave(ticket, photoGeneration: 1), isFalse);
    expect(
      guard.draftFor(ticket,
          photoGeneration: 1, result: result, source: 'camera'),
      isNull,
    );

    // A new analysis in the new session works.
    final fresh = guard.begin(photoGeneration: 1);
    expect(guard.canSave(fresh, photoGeneration: 1), isTrue);
  });

  test('invalid as soon as the account changes, before the event arrives', () {
    final ticket = guard.begin(photoGeneration: 1);
    auth.emit('user-b'); // currentUserId changes synchronously.
    expect(guard.canSave(ticket, photoGeneration: 1), isFalse);
  });

  test('a newer photo invalidates the result', () {
    final ticket = guard.begin(photoGeneration: 1);
    expect(guard.canSave(ticket, photoGeneration: 2), isFalse);
  });

  test('a result obtained without a session is never savable', () async {
    auth = FakeAuthUserSource(null);
    guard.dispose();
    guard = ScanSessionGuard(authUserSource: auth)..start();

    final ticket = guard.begin(photoGeneration: 1);
    expect(ticket.userId, isNull);
    expect(guard.canSave(ticket, photoGeneration: 1), isFalse);

    // Signing in afterwards does not hand the result to the new session.
    auth.emit('user-a');
    await pumpEventQueue();
    expect(guard.canSave(ticket, photoGeneration: 1), isFalse);
  });

  test('dispose cancels the auth subscription', () {
    expect(auth.hasListeners, isTrue);
    guard.dispose();
    expect(auth.hasListeners, isFalse);
  });
}
