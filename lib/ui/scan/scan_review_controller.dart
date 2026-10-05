import 'dart:async';

import 'package:camera_test_app/data/auth_user_source.dart';
import 'package:camera_test_app/data/detector_prediction.dart';
import 'package:camera_test_app/data/inventory_repository.dart';
import 'package:camera_test_app/data/scan_repository.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart' show ImageProvider;
import 'package:uuid/uuid.dart';

/// An unsaved quick-scan result the user chose to keep. Its [scanId] is
/// fixed when the draft is made, before the first save attempt, and every
/// retry sends the same id and payload.
class ScanDraft {
  ScanDraft({
    required this.ownerUserId,
    required this.source,
    required this.result,
    this.image,
    String? scanId,
  }) : scanId = scanId ?? const Uuid().v4();

  final String scanId;
  final String ownerUserId;

  /// 'camera' or 'gallery'.
  final String source;
  final DetectorResult result;

  /// The local photo the predictions came from, when it is still at hand.
  final ImageProvider? image;
}

enum ScanReviewStatus {
  signedOut,

  /// The draft belonged to a session that ended; it was dropped unsaved.
  discarded,
  saving,
  saveFailed,
  loading,
  loadFailed,
  notFound,
  ready,
}

/// How an "Aceptar todas" batch ended. [failure] is null when every target
/// was accepted; otherwise the batch stopped there and only [accepted] of
/// [total] are known to be saved.
class AcceptAllOutcome {
  const AcceptAllOutcome({
    required this.accepted,
    required this.total,
    required this.failure,
  });

  final int accepted;
  final int total;
  final ScanWriteFailure? failure;

  bool get isComplete => failure == null;
}

/// Why saving the draft did not finish.
enum ScanSaveProblem {
  /// Nothing was sent: the detector model could not be looked up.
  lookupFailed,
  write,
}

/// State of the review screen: save the draft once (via create_scan), then
/// load the stored rows and review them one at a time.
///
/// Every async step is tagged with the session it started in; results that
/// arrive after a sign-out or account switch are dropped, and the draft and
/// loaded rows are discarded with the session.
class ScanReviewController extends ChangeNotifier {
  ScanReviewController({
    required ScanRepository repository,
    required AuthUserSource authUserSource,
    ScanDraft? draft,
    String? scanId,
  })  : assert(draft != null || scanId != null),
        _repository = repository,
        _authUserSource = authUserSource,
        _draft = draft,
        _scanId = scanId ?? draft?.scanId;

  final ScanRepository _repository;
  final AuthUserSource _authUserSource;

  StreamSubscription<String?>? _authSubscription;
  String? _userId;
  int _epoch = 0;
  bool _disposed = false;

  ScanDraft? _draft;
  String? _scanId;
  String? _modelId;
  bool _created = false;

  ScanReviewStatus _status = ScanReviewStatus.signedOut;
  ScanRecord? _scan;
  ScanSaveProblem? _saveProblem;
  ScanWriteFailure? _saveFailure;
  ScanWriteFailure? _actionFailure;
  String? _updatingDetectionId;
  bool _isSaving = false;
  bool _isLoading = false;
  bool _isCancelling = false;
  bool _isBatchAccepting = false;
  int _batchTotal = 0;
  int _batchDone = 0;
  AcceptAllOutcome? _acceptAllOutcome;

  ScanReviewStatus get status => _status;
  ScanDraft? get draft => _draft;
  ScanRecord? get scan => _scan;
  List<ScanDetection> get detections => _scan?.detections ?? const [];
  ScanSaveProblem? get saveProblem => _saveProblem;
  ScanWriteFailure? get saveFailure => _saveFailure;

  /// Why the last review or cancel did not apply, until the next action.
  ScanWriteFailure? get actionFailure => _actionFailure;
  String? get updatingDetectionId => _updatingDetectionId;
  bool get isCancelling => _isCancelling;
  bool get isEditable => _scan?.isEditable ?? false;

  /// A write is in flight (or a batch is running, including the gaps between
  /// its writes); leaving now is blocked by the page. Reads are not
  /// included: leaving during a read loses nothing.
  bool get isBusy =>
      _isSaving ||
      _updatingDetectionId != null ||
      _isCancelling ||
      _isBatchAccepting;

  int get pendingCount => detections
      .where((d) => d.reviewStatus == DetectionReviewStatus.pending)
      .length;

  /// Pending detections with a predicted part: what "Aceptar todas" accepts.
  /// Accepted, corrected, rejected and unrecognised rows are never included.
  List<ScanDetection> get acceptableDetections => [
        for (final d in detections)
          if (d.reviewStatus == DetectionReviewStatus.pending &&
              d.predictedPartNumber != null)
            d,
      ];

  bool get canAcceptAll =>
      _status == ScanReviewStatus.ready &&
      isEditable &&
      !isBusy &&
      acceptableDetections.isNotEmpty;

  bool get isBatchAccepting => _isBatchAccepting;
  int get batchTotal => _batchTotal;
  int get batchDone => _batchDone;

  /// How the last "Aceptar todas" ended, until the next action.
  AcceptAllOutcome? get acceptAllOutcome => _acceptAllOutcome;

  void start() {
    _authSubscription ??= _authUserSource.userIdChanges.listen(_onUserChanged);
    _userId = _authUserSource.currentUserId;
    final draft = _draft;
    if (_userId == null) {
      _discard(ScanReviewStatus.signedOut);
    } else if (draft != null && draft.ownerUserId != _userId) {
      _discard(ScanReviewStatus.discarded);
    } else if (draft != null) {
      save();
    } else {
      reload();
    }
  }

  // Saving ------------------------------------------------------------------

  /// Sends the draft through create_scan, then loads the stored rows. Only
  /// runs on an explicit call (opening the review, or "Reintentar"); the
  /// same scan id and payload are reused every time.
  Future<void> save() async {
    final draft = _draft;
    if (_isSaving || draft == null || _created) return;
    final userId = _sessionUser();
    if (userId == null || draft.ownerUserId != userId) {
      _discard(userId == null
          ? ScanReviewStatus.signedOut
          : ScanReviewStatus.discarded);
      return;
    }

    final epoch = _epoch;
    _isSaving = true;
    _status = ScanReviewStatus.saving;
    _saveProblem = null;
    _saveFailure = null;
    _notify();

    try {
      final modelId = _modelId ??= await _lookupModel();
      if (!_isCurrent(epoch) || _sessionUser() != userId) return;

      final result = await _repository.createScan(
        scanId: draft.scanId,
        detectorModelId: modelId,
        source: draft.source,
        predictions: draft.result.predictions,
      );
      if (!_isCurrent(epoch)) return;
      _created = true;
      _scanId = result.scanId;
    } on _LookupFailed {
      if (!_isCurrent(epoch)) return;
      _saveProblem = ScanSaveProblem.lookupFailed;
      _status = ScanReviewStatus.saveFailed;
    } on ScanWriteException catch (error) {
      if (!_isCurrent(epoch)) return;
      _saveProblem = ScanSaveProblem.write;
      _saveFailure = error.failure;
      _status = ScanReviewStatus.saveFailed;
    } catch (_) {
      // Anything unexpected after the request may have gone out: treat it as
      // uncertain so the screen leaves "saving" and offers the same retry.
      if (!_isCurrent(epoch)) return;
      _saveProblem = ScanSaveProblem.write;
      _saveFailure = ScanWriteFailure.uncertain;
      _status = ScanReviewStatus.saveFailed;
    } finally {
      if (_isCurrent(epoch)) _isSaving = false;
    }

    if (_created && _isCurrent(epoch)) {
      await reload();
    } else {
      _notify();
    }
  }

  Future<String> _lookupModel() async {
    try {
      return await _repository.resolveActiveModelId();
    } on ScanWriteException {
      rethrow;
    } catch (_) {
      throw const _LookupFailed();
    }
  }

  // Loading -----------------------------------------------------------------

  /// Reads the stored scan and its detections (never re-creates anything).
  Future<void> reload() async {
    final scanId = _scanId;
    final userId = _sessionUser();
    if (scanId == null || userId == null || _isLoading) return;

    final epoch = _epoch;
    _isLoading = true;
    _status = ScanReviewStatus.loading;
    _notify();
    try {
      final scan = await _repository.loadScan(scanId);
      if (!_isCurrent(epoch)) return;
      _scan = scan;
      _status =
          scan == null ? ScanReviewStatus.notFound : ScanReviewStatus.ready;
    } catch (_) {
      if (!_isCurrent(epoch)) return;
      _status = ScanReviewStatus.loadFailed;
    } finally {
      if (_isCurrent(epoch)) _isLoading = false;
    }
    _notify();
  }

  // Review ------------------------------------------------------------------

  /// accepted, resolved = predicted. Only for recognised detections.
  Future<bool> accept(ScanDetection detection) {
    final predicted = detection.predictedPartNumber;
    if (predicted == null) return Future.value(false);
    return _review(
      detection,
      DetectionReviewStatus.accepted,
      predicted,
      detection.predictedPartName,
    );
  }

  /// corrected, resolved = [part] from the catalog.
  Future<bool> correct(ScanDetection detection, CatalogPart part) => _review(
        detection,
        DetectionReviewStatus.corrected,
        part.partNumber,
        part.name,
      );

  /// rejected, resolved = null.
  Future<bool> reject(ScanDetection detection) =>
      _review(detection, DetectionReviewStatus.rejected, null, null);

  Future<bool> _review(
    ScanDetection detection,
    DetectionReviewStatus status,
    String? resolvedPartNumber,
    String? resolvedPartName,
  ) async {
    if (isBusy || !isEditable) return false;
    final userId = _sessionUser();
    if (userId == null) {
      _discard(ScanReviewStatus.signedOut);
      return false;
    }

    final epoch = _epoch;
    _updatingDetectionId = detection.id;
    _actionFailure = null;
    _acceptAllOutcome = null;
    _notify();

    var applied = false;
    var reloadAfter = false;
    try {
      await _repository.reviewDetection(
        detectionId: detection.id,
        status: status,
        resolvedPartNumber: resolvedPartNumber,
      );
      if (!_isCurrent(epoch)) return false;
      _replaceDetection(detection.reviewed(
        status: status,
        resolvedPartNumber: resolvedPartNumber,
        resolvedPartName: resolvedPartName,
      ));
      applied = true;
    } on ScanWriteException catch (error) {
      if (!_isCurrent(epoch)) return false;
      _actionFailure = error.failure;
      // Zero rows: show what the server actually holds now.
      reloadAfter = error.failure == ScanWriteFailure.notEditable;
    } finally {
      if (_isCurrent(epoch)) _updatingDetectionId = null;
    }
    _notify();
    if (reloadAfter) await reload();
    return applied;
  }

  /// Accepts every [acceptableDetections] row with its predicted part, one
  /// existing review UPDATE at a time. Not atomic: the first failure (or
  /// zero-row update) stops the batch, keeps what was saved, and re-reads
  /// the real state. A session change stops it without further writes and
  /// drops whatever is still in flight. Call only after the user confirmed.
  Future<void> acceptAllRecognised() async {
    if (!canAcceptAll) return;
    final userId = _sessionUser();
    if (userId == null) {
      _discard(ScanReviewStatus.signedOut);
      return;
    }
    final targets = acceptableDetections;

    final epoch = _epoch;
    _isBatchAccepting = true;
    _batchTotal = targets.length;
    _batchDone = 0;
    _actionFailure = null;
    _acceptAllOutcome = null;
    _notify();

    ScanWriteFailure? failure;
    try {
      for (final target in targets) {
        if (!_isCurrent(epoch)) return;
        if (_sessionUser() != userId) {
          failure = ScanWriteFailure.signedOut;
          break;
        }
        try {
          await _repository.reviewDetection(
            detectionId: target.id,
            status: DetectionReviewStatus.accepted,
            resolvedPartNumber: target.predictedPartNumber,
          );
        } on ScanWriteException catch (error) {
          failure = error.failure;
          break;
        }
        if (!_isCurrent(epoch)) return;
        _replaceDetection(target.reviewed(
          status: DetectionReviewStatus.accepted,
          resolvedPartNumber: target.predictedPartNumber,
          resolvedPartName: target.predictedPartName,
        ));
        _batchDone++;
        _notify();
      }
    } catch (_) {
      // Unexpected: the write in progress may or may not have landed.
      failure = ScanWriteFailure.uncertain;
    } finally {
      if (_isCurrent(epoch)) _isBatchAccepting = false;
    }
    if (!_isCurrent(epoch)) return;

    _acceptAllOutcome = AcceptAllOutcome(
      accepted: _batchDone,
      total: _batchTotal,
      failure: failure,
    );
    _notify();
    // Partial: show what the server really holds now (reload itself checks
    // the session and reports its own failure with a retry).
    if (failure != null) await reload();
  }

  void _replaceDetection(ScanDetection updated) {
    final scan = _scan;
    if (scan == null) return;
    _scan = ScanRecord(
      id: scan.id,
      source: scan.source,
      status: scan.status,
      createdAt: scan.createdAt,
      detectionCount: scan.detectionCount,
      detections: List.unmodifiable([
        for (final d in scan.detections) d.id == updated.id ? updated : d,
      ]),
    );
  }

  // Cancel ------------------------------------------------------------------

  /// Marks the scan cancelled (nothing is deleted). Call only after the user
  /// confirmed it.
  Future<bool> cancelScan() async {
    final scanId = _scan?.id;
    if (scanId == null || isBusy || !isEditable) return false;
    if (_sessionUser() == null) {
      _discard(ScanReviewStatus.signedOut);
      return false;
    }

    final epoch = _epoch;
    _isCancelling = true;
    _actionFailure = null;
    _acceptAllOutcome = null;
    _notify();
    var cancelled = false;
    try {
      await _repository.cancelScan(scanId);
      if (!_isCurrent(epoch)) return false;
      cancelled = true;
    } on ScanWriteException catch (error) {
      if (!_isCurrent(epoch)) return false;
      _actionFailure = error.failure;
    } finally {
      if (_isCurrent(epoch)) _isCancelling = false;
    }
    _notify();
    // Show the stored state either way (cancelled, or whatever it is now).
    await reload();
    return cancelled;
  }

  // Session -----------------------------------------------------------------

  /// The signed-in user, double-checked against the auth source right before
  /// a request is made.
  String? _sessionUser() {
    final current = _authUserSource.currentUserId;
    return current != null && current == _userId ? current : null;
  }

  void _onUserChanged(String? userId) {
    if (userId == _userId) return;
    _userId = userId;
    _discard(userId == null
        ? ScanReviewStatus.signedOut
        : ScanReviewStatus.discarded);
  }

  /// Drops the draft and everything loaded for the previous session, and
  /// invalidates whatever is still in flight for it.
  void _discard(ScanReviewStatus status) {
    _epoch++;
    _draft = null;
    _scan = null;
    _scanId = null;
    _modelId = null;
    _isSaving = false;
    _isLoading = false;
    _isCancelling = false;
    _isBatchAccepting = false;
    _batchTotal = 0;
    _batchDone = 0;
    _updatingDetectionId = null;
    _saveProblem = null;
    _saveFailure = null;
    _actionFailure = null;
    _acceptAllOutcome = null;
    _status = status;
    _notify();
  }

  bool _isCurrent(int epoch) => !_disposed && epoch == _epoch;

  void _notify() {
    if (!_disposed) notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _authSubscription?.cancel();
    super.dispose();
  }
}

class _LookupFailed implements Exception {
  const _LookupFailed();
}
