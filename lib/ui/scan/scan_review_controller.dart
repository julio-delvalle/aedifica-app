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

/// One resolved part and how many units confirming would add.
class ConfirmPartLine {
  const ConfirmPartLine({
    required this.partNumber,
    required this.name,
    required this.quantity,
  });

  final String partNumber;
  final String? name;
  final int quantity;
}

/// What "Agregar al inventario" would apply, computed from the loaded rows
/// the same way confirm_scan does: accepted/corrected grouped by resolved
/// part, rejected excluded. The server's answer remains the authority.
class ConfirmSummary {
  const ConfirmSummary({
    required this.lines,
    required this.totalUnits,
    required this.rejectedCount,
  });

  /// Ordered by part number.
  final List<ConfirmPartLine> lines;
  final int totalUnits;
  final int rejectedCount;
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
  bool _isPreparingConfirmation = false;
  bool _isConfirming = false;
  ConfirmScanResult? _confirmation;
  ScanWriteFailure? _confirmFailure;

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
      _isBatchAccepting ||
      _isConfirming;

  bool get isConfirming => _isConfirming;
  bool get isPreparingConfirmation => _isPreparingConfirmation;

  /// The server-confirmed result of "Agregar al inventario" in this screen,
  /// kept even if the re-read that follows it fails.
  ConfirmScanResult? get confirmation => _confirmation;

  /// The loaded scan is confirmed, whether this screen received the RPC
  /// answer or only learnt it from a re-read.
  bool get isConfirmed => _scan?.status == 'confirmed';

  /// Why the last confirmation did not report a result.
  ScanWriteFailure? get confirmFailure => _confirmFailure;

  /// Saved, still pending_review, fully reviewed and idle.
  bool get canConfirm =>
      _status == ScanReviewStatus.ready &&
      _scan != null &&
      isEditable &&
      pendingCount == 0 &&
      !isBusy &&
      !_isPreparingConfirmation;

  ConfirmSummary get confirmSummary {
    final byPart = <String, int>{};
    final names = <String, String?>{};
    var rejected = 0;
    for (final d in detections) {
      switch (d.reviewStatus) {
        case DetectionReviewStatus.accepted:
        case DetectionReviewStatus.corrected:
          final part = d.resolvedPartNumber;
          if (part == null) continue;
          byPart[part] = (byPart[part] ?? 0) + 1;
          names[part] ??= d.resolvedPartName;
        case DetectionReviewStatus.rejected:
          rejected++;
        case DetectionReviewStatus.pending:
          break;
      }
    }
    final parts = byPart.keys.toList()..sort();
    return ConfirmSummary(
      lines: [
        for (final part in parts)
          ConfirmPartLine(
            partNumber: part,
            name: names[part],
            quantity: byPart[part]!,
          ),
      ],
      totalUnits: byPart.values.fold(0, (sum, n) => sum + n),
      rejectedCount: rejected,
    );
  }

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
      // A valid read showing the scan confirmed settles an uncertain
      // confirmation (e.g. the answer was lost but the server applied it).
      // A failed read leaves the uncertainty in place.
      if (scan?.status == 'confirmed') _confirmFailure = null;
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

  // Confirmation ------------------------------------------------------------

  /// Re-reads the scan right before the confirmation dialog, so the summary
  /// reflects the stored state. Returns whether confirming is still possible.
  Future<bool> refreshForConfirmation() async {
    if (!canConfirm) return false;
    final epoch = _epoch;
    _isPreparingConfirmation = true;
    _notify();
    try {
      await reload();
    } finally {
      if (_isCurrent(epoch)) _isPreparingConfirmation = false;
    }
    if (!_isCurrent(epoch)) return false;
    _notify();
    return canConfirm;
  }

  /// Sends confirm_scan for this scan once (call only after the user
  /// confirmed the summary). Never retries on its own; a manual retry uses
  /// the same scan id, which the server treats idempotently.
  Future<void> confirm() async {
    final scan = _scan;
    if (scan == null || !canConfirm) return;
    final userId = _sessionUser();
    if (userId == null) {
      _discard(ScanReviewStatus.signedOut);
      return;
    }

    final epoch = _epoch;
    _isConfirming = true;
    _confirmFailure = null;
    _actionFailure = null;
    _acceptAllOutcome = null;
    _notify();

    ConfirmScanResult? result;
    try {
      result = await _repository.confirmScan(scan.id);
      if (!_isCurrent(epoch)) return;
      _confirmation = result;
      // Read-only right away; the re-read below shows the stored state.
      _scan = ScanRecord(
        id: scan.id,
        source: scan.source,
        status: 'confirmed',
        createdAt: scan.createdAt,
        detectionCount: scan.detectionCount,
        detections: _scan?.detections ?? scan.detections,
      );
    } on ScanWriteException catch (error) {
      if (!_isCurrent(epoch)) return;
      _confirmFailure = error.failure;
    } catch (_) {
      // After the request went out: it may have been applied.
      if (!_isCurrent(epoch)) return;
      _confirmFailure = ScanWriteFailure.uncertain;
    } finally {
      if (_isCurrent(epoch)) _isConfirming = false;
    }
    _notify();

    final failure = _confirmFailure;
    if (result != null ||
        failure == ScanWriteFailure.notEditable ||
        failure == ScanWriteFailure.pendingDetections) {
      await reload();
    }
  }

  /// "Comprobar estado" after an uncertain confirmation: re-reads the scan;
  /// if it is now confirmed, the page shows it read-only.
  Future<void> checkConfirmationState() => reload();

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
    _isPreparingConfirmation = false;
    _isConfirming = false;
    _confirmation = null;
    _confirmFailure = null;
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
