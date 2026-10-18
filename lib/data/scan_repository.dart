import 'package:camera_test_app/data/detector_prediction.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

enum DetectionReviewStatus { pending, accepted, corrected, rejected }

DetectionReviewStatus _reviewStatusFrom(String value) {
  switch (value) {
    case 'accepted':
      return DetectionReviewStatus.accepted;
    case 'corrected':
      return DetectionReviewStatus.corrected;
    case 'rejected':
      return DetectionReviewStatus.rejected;
    case 'pending':
      return DetectionReviewStatus.pending;
  }
  throw FormatException('Unknown review_status: $value');
}

/// One stored row of public.detections, with catalog names when available.
class ScanDetection {
  final String id;
  final int classId;
  final String rawClass;
  final double confidence;
  final double bboxX;
  final double bboxY;
  final double bboxWidth;
  final double bboxHeight;
  final String? predictedPartNumber;
  final String? predictedPartName;
  final DetectionReviewStatus reviewStatus;
  final String? resolvedPartNumber;
  final String? resolvedPartName;

  const ScanDetection({
    required this.id,
    required this.classId,
    required this.rawClass,
    required this.confidence,
    required this.bboxX,
    required this.bboxY,
    required this.bboxWidth,
    required this.bboxHeight,
    required this.predictedPartNumber,
    required this.predictedPartName,
    required this.reviewStatus,
    required this.resolvedPartNumber,
    required this.resolvedPartName,
  });

  factory ScanDetection.fromRow(Map<String, dynamic> row) {
    final predicted = row['predicted'] as Map<String, dynamic>?;
    final resolved = row['resolved'] as Map<String, dynamic>?;
    return ScanDetection(
      id: row['id'] as String,
      classId: (row['class_id'] as num).toInt(),
      rawClass: row['raw_class'] as String,
      confidence: (row['confidence'] as num).toDouble(),
      bboxX: (row['bbox_x'] as num).toDouble(),
      bboxY: (row['bbox_y'] as num).toDouble(),
      bboxWidth: (row['bbox_width'] as num).toDouble(),
      bboxHeight: (row['bbox_height'] as num).toDouble(),
      predictedPartNumber: row['predicted_part_number'] as String?,
      predictedPartName: predicted?['name'] as String?,
      reviewStatus: _reviewStatusFrom(row['review_status'] as String),
      resolvedPartNumber: row['resolved_part_number'] as String?,
      resolvedPartName: resolved?['name'] as String?,
    );
  }

  /// This row after a review the server confirmed.
  ScanDetection reviewed({
    required DetectionReviewStatus status,
    required String? resolvedPartNumber,
    required String? resolvedPartName,
  }) {
    return ScanDetection(
      id: id,
      classId: classId,
      rawClass: rawClass,
      confidence: confidence,
      bboxX: bboxX,
      bboxY: bboxY,
      bboxWidth: bboxWidth,
      bboxHeight: bboxHeight,
      predictedPartNumber: predictedPartNumber,
      predictedPartName: predictedPartName,
      reviewStatus: status,
      resolvedPartNumber: resolvedPartNumber,
      resolvedPartName: resolvedPartName,
    );
  }
}

/// A stored scan, optionally with its detections.
class ScanRecord {
  final String id;
  final String source;
  final String status;
  final DateTime createdAt;
  final int detectionCount;
  final List<ScanDetection> detections;

  const ScanRecord({
    required this.id,
    required this.source,
    required this.status,
    required this.createdAt,
    required this.detectionCount,
    this.detections = const [],
  });

  bool get isEditable => status == 'pending_review';
}

/// What public.create_scan reported.
class CreateScanResult {
  final String scanId;
  final int detectionCount;
  final bool alreadyCreated;

  const CreateScanResult({
    required this.scanId,
    required this.detectionCount,
    required this.alreadyCreated,
  });
}

/// What public.confirm_scan reported. [appliedTransactionCount] counts the
/// inventory movements written — one per resolved part — not detections or
/// units; [totalQuantityAdded] is the number of units.
class ConfirmScanResult {
  final String scanId;
  final int appliedTransactionCount;
  final int totalQuantityAdded;
  final bool alreadyConfirmed;

  const ConfirmScanResult({
    required this.scanId,
    required this.appliedTransactionCount,
    required this.totalQuantityAdded,
    required this.alreadyConfirmed,
  });
}

enum ScanWriteFailure {
  /// No valid session.
  signedOut,

  /// roboflow/aedifica/12 is not registered or not active.
  modelUnavailable,

  /// The server rejected the payload as malformed.
  invalidPayload,

  /// The scan id is already used with other content or by someone else.
  conflict,

  /// The row is no longer editable (scan not pending, or not found):
  /// the update affected zero rows, or the scan left pending_review.
  notEditable,

  /// confirm_scan refused: some detections are still pending review.
  pendingDetections,

  /// The server answered with another error; nothing was written.
  rejected,

  /// No usable answer: the write may or may not have happened.
  uncertain,
}

class ScanWriteException implements Exception {
  const ScanWriteException(this.failure);

  final ScanWriteFailure failure;

  @override
  String toString() => 'ScanWriteException($failure)';
}

/// Scans and detections of the signed-in user, through the app's normal
/// client and RLS. Scans are only created through public.create_scan; the
/// review writes are UPDATEs of the two columns RLS allows. Inventory is
/// never touched here (scan confirmation belongs to M2.5).
class ScanRepository {
  ScanRepository({SupabaseClient? client})
      : _client = client ?? Supabase.instance.client;

  final SupabaseClient _client;

  /// Name and version come from detector_prediction.dart, the same pair the
  /// request targets and the parser accepts.
  static const String detectorProvider = 'roboflow';

  static const String _detectionSelect =
      'id, class_id, raw_class, confidence, bbox_x, bbox_y, bbox_width, '
      'bbox_height, predicted_part_number, resolved_part_number, '
      'review_status, '
      'predicted:parts!detections_predicted_part_number_fkey(name), '
      'resolved:parts!detections_resolved_part_number_fkey(name)';

  /// The id of the registered, active detector model for persisted scans.
  Future<String> resolveActiveModelId() async {
    final row = await _client
        .from('detector_models')
        .select('id, is_active')
        .eq('provider', detectorProvider)
        .eq('model_name', detectorModelName)
        .eq('model_version', detectorModelVersion)
        .maybeSingle();
    if (row == null || row['is_active'] != true) {
      throw const ScanWriteException(ScanWriteFailure.modelUnavailable);
    }
    return row['id'] as String;
  }

  /// Creates (or recognises a retry of) scan [scanId] with [predictions].
  /// Throws [ScanWriteException]; never retries on its own.
  Future<CreateScanResult> createScan({
    required String scanId,
    required String detectorModelId,
    required String source,
    required List<DetectorPrediction> predictions,
  }) async {
    final Object? result;
    try {
      result = await _client.rpc(
        'create_scan',
        params: {
          'p_scan_id': scanId,
          'p_detector_model_id': detectorModelId,
          'p_source': source,
          'p_detections': [for (final p in predictions) p.toRpcJson()],
        },
      );
    } catch (error) {
      throw ScanWriteException(_classifyCreate(error));
    }
    return _parseCreateResult(
      result,
      scanId: scanId,
      detectionCount: predictions.length,
    );
  }

  /// Exactly one row describing the scan that was sent: same id, the same
  /// number of detections, and a boolean already_created. Anything else is
  /// [ScanWriteFailure.uncertain]: the server answered, so the scan may well
  /// have been saved, but this answer can't confirm it.
  static CreateScanResult _parseCreateResult(
    Object? result, {
    required String scanId,
    required int detectionCount,
  }) {
    const uncertain = ScanWriteException(ScanWriteFailure.uncertain);
    if (result is! List || result.length != 1) throw uncertain;
    final row = result.single;
    if (row is! Map) throw uncertain;

    final savedId = row['saved_scan_id'];
    final savedCount = row['saved_detection_count'];
    final alreadyCreated = row['already_created'];
    if (savedId is! String || savedId != scanId) throw uncertain;
    if (savedCount is! int || savedCount < 0 || savedCount != detectionCount) {
      throw uncertain;
    }
    if (alreadyCreated is! bool) throw uncertain;

    return CreateScanResult(
      scanId: savedId,
      detectionCount: savedCount,
      alreadyCreated: alreadyCreated,
    );
  }

  /// The scan [scanId] with its stored detections in reading order (top to
  /// bottom, then left to right), or null if it isn't visible to the caller.
  Future<ScanRecord?> loadScan(String scanId) async {
    final scan = await _client
        .from('scans')
        .select('id, source, status, created_at')
        .eq('id', scanId)
        .maybeSingle();
    if (scan == null) return null;
    final rows = await _client
        .from('detections')
        .select(_detectionSelect)
        .eq('scan_id', scanId)
        // postgrest-dart orders descending unless told otherwise.
        .order('bbox_y', ascending: true)
        .order('bbox_x', ascending: true)
        .order('id', ascending: true);
    final detections = rows.map(ScanDetection.fromRow).toList();
    return ScanRecord(
      id: scan['id'] as String,
      source: scan['source'] as String,
      status: scan['status'] as String,
      createdAt: DateTime.parse(scan['created_at'] as String),
      detectionCount: detections.length,
      detections: List.unmodifiable(detections),
    );
  }

  /// [userId]'s scans still waiting for review, newest first.
  Future<List<ScanRecord>> listPendingScans(String userId) async {
    final rows = await _client
        .from('scans')
        .select('id, source, status, created_at, detections(count)')
        .eq('user_id', userId)
        .eq('status', 'pending_review')
        .order('created_at', ascending: false)
        .order('id', ascending: true);
    return rows.map((row) {
      final counts = row['detections'] as List<dynamic>? ?? const [];
      final count = counts.isEmpty
          ? 0
          : ((counts.first as Map<String, dynamic>)['count'] as num).toInt();
      return ScanRecord(
        id: row['id'] as String,
        source: row['source'] as String,
        status: row['status'] as String,
        createdAt: DateTime.parse(row['created_at'] as String),
        detectionCount: count,
      );
    }).toList();
  }

  /// Sets one detection's review. Only review_status and
  /// resolved_part_number are sent. Zero affected rows (scan no longer
  /// pending, or not visible) is reported as [ScanWriteFailure.notEditable].
  Future<void> reviewDetection({
    required String detectionId,
    required DetectionReviewStatus status,
    required String? resolvedPartNumber,
  }) async {
    final List<Map<String, dynamic>> rows;
    try {
      rows = await _client
          .from('detections')
          .update({
            'review_status': status.name,
            'resolved_part_number': resolvedPartNumber,
          })
          .eq('id', detectionId)
          .select('id');
    } catch (error) {
      throw ScanWriteException(_classifyUpdate(error));
    }
    if (rows.isEmpty) {
      throw const ScanWriteException(ScanWriteFailure.notEditable);
    }
  }

  /// Adds the reviewed scan [scanId] to the inventory through
  /// public.confirm_scan — the only way this app changes inventory from a
  /// scan. The server groups accepted/corrected detections by resolved part,
  /// excludes rejected ones, and is idempotent: calling it again for the
  /// same scan reports already_confirmed instead of adding twice.
  /// Throws [ScanWriteException]; never retries on its own.
  Future<ConfirmScanResult> confirmScan(String scanId) async {
    final Object? result;
    try {
      result = await _client.rpc(
        'confirm_scan',
        params: {'p_scan_id': scanId},
      );
    } catch (error) {
      throw ScanWriteException(_classifyConfirm(error));
    }
    return _parseConfirmResult(result, scanId: scanId);
  }

  /// Exactly one row for [scanId] with non-negative integer counts and a
  /// boolean already_confirmed; anything else is
  /// [ScanWriteFailure.uncertain] (the server answered, so the inventory may
  /// already have changed).
  static ConfirmScanResult _parseConfirmResult(
    Object? result, {
    required String scanId,
  }) {
    const uncertain = ScanWriteException(ScanWriteFailure.uncertain);
    if (result is! List || result.length != 1) throw uncertain;
    final row = result.single;
    if (row is! Map) throw uncertain;

    final confirmedId = row['confirmed_scan_id'];
    final movements = row['applied_transaction_count'];
    final units = row['total_quantity_added'];
    final alreadyConfirmed = row['already_confirmed'];
    if (confirmedId is! String || confirmedId != scanId) throw uncertain;
    if (movements is! int || movements < 0) throw uncertain;
    if (units is! int || units < 0) throw uncertain;
    if (alreadyConfirmed is! bool) throw uncertain;

    return ConfirmScanResult(
      scanId: confirmedId,
      appliedTransactionCount: movements,
      totalQuantityAdded: units,
      alreadyConfirmed: alreadyConfirmed,
    );
  }

  /// Marks a pending scan as cancelled. Nothing is deleted.
  Future<void> cancelScan(String scanId) async {
    final List<Map<String, dynamic>> rows;
    try {
      rows = await _client
          .from('scans')
          .update({'status': 'cancelled'})
          .eq('id', scanId)
          .eq('status', 'pending_review')
          .select('id');
    } catch (error) {
      throw ScanWriteException(_classifyUpdate(error));
    }
    if (rows.isEmpty) {
      throw const ScanWriteException(ScanWriteFailure.notEditable);
    }
  }

  static ScanWriteFailure _classifyCreate(Object error) {
    final failure = _classifyCommon(error);
    if (failure != null) return failure;
    final message = (error as PostgrestException).message;
    if (message.contains('detector model is not available') ||
        message.contains('detector_model_id is required')) {
      return ScanWriteFailure.modelUnavailable;
    }
    if (message.contains('invalid detection') ||
        message.contains('detections must be') ||
        message.contains('source must be') ||
        message.contains('scan_id is required')) {
      return ScanWriteFailure.invalidPayload;
    }
    if (message.contains('scan id is not available') ||
        message.contains('different content')) {
      return ScanWriteFailure.conflict;
    }
    return ScanWriteFailure.rejected;
  }

  static ScanWriteFailure _classifyUpdate(Object error) {
    final failure = _classifyCommon(error);
    if (failure != null) return failure;
    // Raised by the detections_require_pending_scan trigger when the scan
    // was confirmed or cancelled while this review was being sent.
    if ((error as PostgrestException).message.contains(
          'scan is not pending review',
        )) {
      return ScanWriteFailure.notEditable;
    }
    return ScanWriteFailure.rejected;
  }

  static ScanWriteFailure _classifyConfirm(Object error) {
    final failure = _classifyCommon(error);
    if (failure != null) return failure;
    final message = (error as PostgrestException).message;
    if (message.contains('scan has unreviewed detections')) {
      return ScanWriteFailure.pendingDetections;
    }
    if (message.contains('scan not found') ||
        message.contains('cannot be confirmed from its current status')) {
      return ScanWriteFailure.notEditable;
    }
    return ScanWriteFailure.rejected;
  }

  /// Session and transport cases shared by every write; null when the
  /// error is a PostgREST answer that needs a call-specific reading.
  static ScanWriteFailure? _classifyCommon(Object error) {
    if (error is AuthException) return ScanWriteFailure.signedOut;
    if (error is! PostgrestException) return ScanWriteFailure.uncertain;
    final code = error.code ?? '';
    // Non-JSON error bodies (e.g. a gateway timeout) carry only the HTTP
    // status: the database may still have committed the change.
    if (RegExp(r'^\d{3}$').hasMatch(code)) {
      return code == '401' || code == '403'
          ? ScanWriteFailure.signedOut
          : ScanWriteFailure.uncertain;
    }
    if (error.message.contains('authentication required') ||
        code == '42501' ||
        code.startsWith('PGRST3')) {
      return ScanWriteFailure.signedOut;
    }
    return null;
  }
}
