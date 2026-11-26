// Offline fake for ScanRepository. By default it behaves like the server
// (create_scan stores pending rows and maps the two registered classes,
// loads return what is stored, reviews update it); tests override a handler
// to hold a call open or make it fail.

import 'package:camera_test_app/data/detector_prediction.dart';
import 'package:camera_test_app/data/scan_repository.dart';

class CreateCall {
  CreateCall(this.scanId, this.detectorModelId, this.source, this.predictions);

  final String scanId;
  final String detectorModelId;
  final String source;
  final List<DetectorPrediction> predictions;

  List<Map<String, Object>> get payload =>
      [for (final p in predictions) p.toRpcJson()];
}

class ReviewCall {
  const ReviewCall(this.detectionId, this.status, this.resolvedPartNumber);

  final String detectionId;
  final DetectionReviewStatus status;
  final String? resolvedPartNumber;

  @override
  bool operator ==(Object other) =>
      other is ReviewCall &&
      other.detectionId == detectionId &&
      other.status == status &&
      other.resolvedPartNumber == resolvedPartNumber;

  @override
  int get hashCode => Object.hash(detectionId, status, resolvedPartNumber);

  @override
  String toString() => 'ReviewCall($detectionId, $status, $resolvedPartNumber)';
}

const partNames = {
  '3001': 'Brick 2 x 4',
  '3003': 'Brick 2 x 2',
  '3023': 'Plate 1 x 2',
  '3040': 'Slope Brick 2 x 1',
};

/// The registry seeded for roboflow/aedifica/14, the same as /13's (15/3040
/// belongs to /12 only, so it stays unrecognised here).
String? registeredPart(int classId, String rawClass) {
  if (classId == 0 && rawClass == '3003') return '3003';
  if (classId == 1 && rawClass == '3001') return '3001';
  if (classId == 2 && rawClass == '3040') return '3040';
  return null;
}

ScanDetection storedDetection(
  String id,
  DetectorPrediction p, {
  DetectionReviewStatus status = DetectionReviewStatus.pending,
  String? resolved,
}) {
  final predicted = registeredPart(p.classId, p.rawClass);
  return ScanDetection(
    id: id,
    classId: p.classId,
    rawClass: p.rawClass,
    confidence: p.confidence,
    bboxX: p.bboxX,
    bboxY: p.bboxY,
    bboxWidth: p.bboxWidth,
    bboxHeight: p.bboxHeight,
    predictedPartNumber: predicted,
    predictedPartName: partNames[predicted],
    reviewStatus: status,
    resolvedPartNumber: resolved,
    resolvedPartName: partNames[resolved],
  );
}

class FakeScanRepository implements ScanRepository {
  String modelId = 'model-aedifica-11';

  /// Scans "on the server", by id.
  final Map<String, ScanRecord> stored = {};

  int resolveCalls = 0;
  Future<String> Function()? resolveHandler;

  final List<CreateCall> createCalls = [];
  Future<CreateScanResult> Function(CreateCall call)? createHandler;

  final List<String> loadCalls = [];
  Future<ScanRecord?> Function(String scanId)? loadHandler;

  final List<String> listCalls = [];
  Future<List<ScanRecord>> Function(String userId)? listHandler;

  final List<ReviewCall> reviewCalls = [];
  Future<void> Function(ReviewCall call)? reviewHandler;

  final List<String> cancelCalls = [];
  Future<void> Function(String scanId)? cancelHandler;

  final List<String> confirmCalls = [];
  Future<ConfirmScanResult> Function(String scanId)? confirmHandler;

  /// Movements written per confirmed scan (part → units), like the ledger.
  final Map<String, Map<String, int>> ledger = {};

  /// Units per part added by confirmations, like user_inventory.
  final Map<String, int> inventory = {};

  @override
  Future<ConfirmScanResult> confirmScan(String scanId) {
    confirmCalls.add(scanId);
    return confirmHandler?.call(scanId) ??
        Future.sync(() => serverConfirm(scanId));
  }

  /// What confirm_scan does: idempotent, refuses pending rows, groups
  /// accepted/corrected by resolved part and excludes rejected ones.
  ConfirmScanResult serverConfirm(String scanId) {
    final scan = stored[scanId];
    if (scan == null) {
      throw const ScanWriteException(ScanWriteFailure.notEditable);
    }
    if (scan.status == 'confirmed') {
      final applied = ledger[scanId] ?? const {};
      return ConfirmScanResult(
        scanId: scanId,
        appliedTransactionCount: applied.length,
        totalQuantityAdded: applied.values.fold(0, (sum, n) => sum + n),
        alreadyConfirmed: true,
      );
    }
    if (scan.status != 'pending_review') {
      throw const ScanWriteException(ScanWriteFailure.notEditable);
    }
    if (scan.detections
        .any((d) => d.reviewStatus == DetectionReviewStatus.pending)) {
      throw const ScanWriteException(ScanWriteFailure.pendingDetections);
    }
    final applied = <String, int>{};
    for (final d in scan.detections) {
      if (d.reviewStatus == DetectionReviewStatus.accepted ||
          d.reviewStatus == DetectionReviewStatus.corrected) {
        applied[d.resolvedPartNumber!] =
            (applied[d.resolvedPartNumber!] ?? 0) + 1;
      }
    }
    ledger[scanId] = applied;
    applied.forEach((part, n) => inventory[part] = (inventory[part] ?? 0) + n);
    stored[scanId] = withScan(scan, status: 'confirmed');
    return ConfirmScanResult(
      scanId: scanId,
      appliedTransactionCount: applied.length,
      totalQuantityAdded: applied.values.fold(0, (sum, n) => sum + n),
      alreadyConfirmed: false,
    );
  }

  @override
  Future<String> resolveActiveModelId() {
    resolveCalls++;
    return resolveHandler?.call() ?? Future.value(modelId);
  }

  @override
  Future<CreateScanResult> createScan({
    required String scanId,
    required String detectorModelId,
    required String source,
    required List<DetectorPrediction> predictions,
  }) {
    final call = CreateCall(scanId, detectorModelId, source, predictions);
    createCalls.add(call);
    return createHandler?.call(call) ?? Future.value(serverCreate(call));
  }

  /// What create_scan does: store pending rows (once) and report them.
  CreateScanResult serverCreate(CreateCall call) {
    final existing = stored[call.scanId];
    if (existing != null) {
      return CreateScanResult(
        scanId: call.scanId,
        detectionCount: existing.detections.length,
        alreadyCreated: true,
      );
    }
    stored[call.scanId] = ScanRecord(
      id: call.scanId,
      source: call.source,
      status: 'pending_review',
      createdAt: DateTime.utc(2026, 10, 5, 12),
      detectionCount: call.predictions.length,
      detections: [
        for (var i = 0; i < call.predictions.length; i++)
          storedDetection('det-${i + 1}', call.predictions[i]),
      ],
    );
    return CreateScanResult(
      scanId: call.scanId,
      detectionCount: call.predictions.length,
      alreadyCreated: false,
    );
  }

  @override
  Future<ScanRecord?> loadScan(String scanId) {
    loadCalls.add(scanId);
    return loadHandler?.call(scanId) ?? Future.value(stored[scanId]);
  }

  @override
  Future<List<ScanRecord>> listPendingScans(String userId) {
    listCalls.add(userId);
    return listHandler?.call(userId) ??
        Future.value(stored.values
            .where((scan) => scan.status == 'pending_review')
            .toList());
  }

  @override
  Future<void> reviewDetection({
    required String detectionId,
    required DetectionReviewStatus status,
    required String? resolvedPartNumber,
  }) {
    final call = ReviewCall(detectionId, status, resolvedPartNumber);
    reviewCalls.add(call);
    return reviewHandler?.call(call) ?? Future.sync(() => serverReview(call));
  }

  void serverReview(ReviewCall call) {
    for (final entry in stored.entries) {
      final scan = entry.value;
      final index = scan.detections.indexWhere((d) => d.id == call.detectionId);
      if (index < 0) continue;
      if (!scan.isEditable) {
        throw const ScanWriteException(ScanWriteFailure.notEditable);
      }
      final detections = [...scan.detections];
      detections[index] = detections[index].reviewed(
        status: call.status,
        resolvedPartNumber: call.resolvedPartNumber,
        resolvedPartName: partNames[call.resolvedPartNumber],
      );
      stored[entry.key] = withScan(scan, detections: detections);
      return;
    }
    throw const ScanWriteException(ScanWriteFailure.notEditable);
  }

  @override
  Future<void> cancelScan(String scanId) {
    cancelCalls.add(scanId);
    return cancelHandler?.call(scanId) ??
        Future.sync(() {
          final scan = stored[scanId];
          if (scan == null || !scan.isEditable) {
            throw const ScanWriteException(ScanWriteFailure.notEditable);
          }
          stored[scanId] = withScan(scan, status: 'cancelled');
        });
  }
}

ScanRecord withScan(
  ScanRecord scan, {
  String? status,
  List<ScanDetection>? detections,
}) {
  return ScanRecord(
    id: scan.id,
    source: scan.source,
    status: status ?? scan.status,
    createdAt: scan.createdAt,
    detectionCount: (detections ?? scan.detections).length,
    detections: detections ?? scan.detections,
  );
}
