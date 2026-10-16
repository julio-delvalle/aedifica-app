// Offline tests for ScanRepository: the exact requests it makes (through an
// in-memory HTTP client) and how it reads answers and failures.

import 'dart:convert';

import 'package:camera_test_app/data/detector_prediction.dart';
import 'package:camera_test_app/data/scan_repository.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// A publishable-key client served by [handler]. Token auto-refresh is off so
/// no periodic GoTrue timer is started; callers dispose it.
SupabaseClient fakeClient(
  Future<http.Response> Function(http.Request request) handler,
) {
  return SupabaseClient(
    'https://example.supabase.co',
    'test-publishable-key',
    httpClient: MockClient(handler),
    authOptions: const AuthClientOptions(autoRefreshToken: false),
  );
}

http.Response jsonResponse(http.Request request, Object body,
    {int status = 200}) {
  return http.Response(
    jsonEncode(body),
    status,
    headers: {'content-type': 'application/json'},
    request: request,
  );
}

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
      classId: 2,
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

void main() {
  late List<http.Request> requests;

  ScanRepository repositoryWith(
    Future<http.Response> Function(http.Request request) handler,
  ) {
    requests = [];
    final client = fakeClient((request) {
      requests.add(request);
      return handler(request);
    });
    addTearDown(client.dispose);
    return ScanRepository(client: client);
  }

  group('resolveActiveModelId', () {
    test('looks the model up by provider, name and version', () async {
      final repository =
          repositoryWith((request) async => jsonResponse(request, [
                {'id': 'model-uuid', 'is_active': true},
              ]));

      expect(await repository.resolveActiveModelId(), 'model-uuid');
      final url = requests.single.url;
      expect(requests.single.method, 'GET');
      expect(url.path, '/rest/v1/detector_models');
      expect(url.queryParameters, {
        'select': 'id,is_active',
        'provider': 'eq.roboflow',
        'model_name': 'eq.aedifica',
        'model_version': 'eq.11',
      });
    });

    test('an inactive or missing model is unavailable', () async {
      for (final body in [
        [
          {'id': 'model-uuid', 'is_active': false}
        ],
        <Object>[],
      ]) {
        final repository =
            repositoryWith((request) async => jsonResponse(request, body));
        await expectLater(
          repository.resolveActiveModelId(),
          throwsA(isA<ScanWriteException>().having(
              (e) => e.failure, 'failure', ScanWriteFailure.modelUnavailable)),
        );
      }
    });
  });

  group('createScan', () {
    test('calls create_scan with exactly the four RPC parameters', () async {
      final repository =
          repositoryWith((request) async => jsonResponse(request, [
                {
                  'saved_scan_id': 'scan-1',
                  'saved_detection_count': 6,
                  'already_created': false,
                },
              ]));

      final result = await repository.createScan(
        scanId: 'scan-1',
        detectorModelId: 'model-uuid',
        source: 'camera',
        predictions: sixPredictions,
      );

      expect(result.scanId, 'scan-1');
      expect(result.detectionCount, 6);
      expect(result.alreadyCreated, isFalse);

      final request = requests.single;
      expect(request.method, 'POST');
      expect(request.url.path, '/rest/v1/rpc/create_scan');
      final body = jsonDecode(request.body) as Map<String, dynamic>;
      expect(
          body.keys,
          unorderedEquals([
            'p_scan_id',
            'p_detector_model_id',
            'p_source',
            'p_detections'
          ]));
      expect(body['p_scan_id'], 'scan-1');
      expect(body['p_detector_model_id'], 'model-uuid');
      expect(body['p_source'], 'camera');
      final detections = body['p_detections'] as List<dynamic>;
      expect(detections, hasLength(6));
      for (final detection in detections) {
        expect(
            (detection as Map).keys,
            unorderedEquals([
              'class_id',
              'raw_class',
              'confidence',
              'bbox_x',
              'bbox_y',
              'bbox_width',
              'bbox_height',
            ]));
      }
      expect(detections.first, {
        'class_id': 0,
        'raw_class': '3003',
        'confidence': 0.91,
        'bbox_x': 0.25,
        'bbox_y': 0.3,
        'bbox_width': 0.1,
        'bbox_height': 0.12,
      });
    });

    test('reports a recognised retry', () async {
      final repository =
          repositoryWith((request) async => jsonResponse(request, [
                {
                  'saved_scan_id': 'scan-1',
                  'saved_detection_count': 6,
                  'already_created': true,
                },
              ]));
      final result = await repository.createScan(
        scanId: 'scan-1',
        detectorModelId: 'model-uuid',
        source: 'gallery',
        predictions: sixPredictions,
      );
      expect(result.alreadyCreated, isTrue);
    });

    Future<ScanWriteFailure> failureFor(
      Future<http.Response> Function(http.Request request) handler,
    ) async {
      final repository = repositoryWith(handler);
      try {
        await repository.createScan(
          scanId: 'scan-1',
          detectorModelId: 'model-uuid',
          source: 'camera',
          predictions: sixPredictions,
        );
      } on ScanWriteException catch (error) {
        return error.failure;
      }
      fail('createScan should have thrown');
    }

    Future<http.Response> Function(http.Request) pgError(
        String code, String message,
        {int status = 400}) {
      return (request) async => jsonResponse(
            request,
            {'code': code, 'message': message, 'details': null, 'hint': null},
            status: status,
          );
    }

    test('maps the RPC errors', () async {
      expect(
          await failureFor(
              pgError('P0001', 'scan already exists with different content')),
          ScanWriteFailure.conflict);
      expect(await failureFor(pgError('P0001', 'scan id is not available')),
          ScanWriteFailure.conflict);
      expect(
          await failureFor(pgError('P0001', 'detector model is not available')),
          ScanWriteFailure.modelUnavailable);
      expect(await failureFor(pgError('P0001', 'invalid detection at index 2')),
          ScanWriteFailure.invalidPayload);
      expect(await failureFor(pgError('P0001', 'authentication required')),
          ScanWriteFailure.signedOut);
      expect(
          await failureFor(pgError(
              '42501', 'permission denied for function create_scan',
              status: 401)),
          ScanWriteFailure.signedOut);
      expect(await failureFor(pgError('XX000', 'internal error')),
          ScanWriteFailure.rejected);
    });

    test('no usable answer is uncertain', () async {
      expect(
        await failureFor((request) async =>
            http.Response('<html>Bad gateway</html>', 502, request: request)),
        ScanWriteFailure.uncertain,
      );
      expect(
        await failureFor(
            (request) async => throw http.ClientException('connection reset')),
        ScanWriteFailure.uncertain,
      );
    });

    test('a 200 answer that is not exactly one valid row is uncertain',
        () async {
      Map<String, Object?> row({
        Object? id = 'scan-1',
        Object? count = 6,
        Object? already = false,
      }) =>
          {
            'saved_scan_id': id,
            'saved_detection_count': count,
            'already_created': already,
          };

      final answers = <String, Object>{
        'empty object': <String, Object>{},
        'empty list': <Object>[],
        'two rows': [row(), row()],
        'row is not an object': ['scan-1'],
        'object instead of list': row(),
        'missing fields': [
          {'saved_scan_id': 'scan-1'}
        ],
        'id is a number': [row(id: 123)],
        'count is a string': [row(count: '6')],
        'count is a double': [row(count: 6.5)],
        'already_created is a string': [row(already: 'false')],
        'already_created is null': [row(already: null)],
        'another scan id': [row(id: 'scan-2')],
        'count differs from what was sent': [row(count: 5)],
        'negative count': [row(count: -1)],
      };
      for (final entry in answers.entries) {
        expect(
          await failureFor(
              (request) async => jsonResponse(request, entry.value)),
          ScanWriteFailure.uncertain,
          reason: entry.key,
        );
      }
    });
  });

  group('reads', () {
    test('loadScan reads the scan, then its rows with part names', () async {
      final repository = repositoryWith((request) async {
        if (request.url.path == '/rest/v1/scans') {
          return jsonResponse(request, [
            {
              'id': 'scan-1',
              'source': 'camera',
              'status': 'pending_review',
              'created_at': '2026-10-05T12:00:00+00:00',
            },
          ]);
        }
        return jsonResponse(request, [
          {
            'id': 'det-1',
            'class_id': 0,
            'raw_class': '3003',
            'confidence': 0.91,
            'bbox_x': 0.25,
            'bbox_y': 0.3,
            'bbox_width': 0.1,
            'bbox_height': 0.12,
            'predicted_part_number': '3003',
            'resolved_part_number': '3003',
            'review_status': 'accepted',
            'predicted': {'name': 'Brick 2 x 2'},
            'resolved': {'name': 'Brick 2 x 2'},
          },
          {
            'id': 'det-2',
            'class_id': 2,
            'raw_class': '3040',
            'confidence': 1,
            'bbox_x': 0,
            'bbox_y': 1,
            'bbox_width': 1,
            'bbox_height': 1,
            'predicted_part_number': null,
            'resolved_part_number': null,
            'review_status': 'pending',
            'predicted': null,
            'resolved': null,
          },
        ]);
      });

      final scan = await repository.loadScan('scan-1');

      expect(requests.map((r) => '${r.method} ${r.url.path}'),
          ['GET /rest/v1/scans', 'GET /rest/v1/detections']);
      expect(requests[0].url.queryParameters, {
        'select': 'id,source,status,created_at',
        'id': 'eq.scan-1',
      });
      final detectionQuery = requests[1].url.queryParameters;
      expect(detectionQuery['scan_id'], 'eq.scan-1');
      expect(detectionQuery['order'],
          'bbox_y.asc.nullslast,bbox_x.asc.nullslast,id.asc.nullslast');
      expect(
          detectionQuery['select'],
          contains(
              'predicted:parts!detections_predicted_part_number_fkey(name)'));
      expect(
          detectionQuery['select'],
          contains(
              'resolved:parts!detections_resolved_part_number_fkey(name)'));

      expect(scan!.isEditable, isTrue);
      expect(scan.detections, hasLength(2));
      final accepted = scan.detections.first;
      expect(accepted.id, 'det-1');
      expect(accepted.reviewStatus, DetectionReviewStatus.accepted);
      expect(accepted.predictedPartName, 'Brick 2 x 2');
      final unknown = scan.detections.last;
      expect(unknown.predictedPartNumber, isNull);
      expect(unknown.confidence, 1.0);
      expect(unknown.bboxX, 0.0);
    });

    test('loadScan returns null for a scan the caller cannot see', () async {
      final repository =
          repositoryWith((request) async => jsonResponse(request, []));
      expect(await repository.loadScan('scan-x'), isNull);
      expect(requests, hasLength(1));
    });

    test('listPendingScans reads only the user pending scans', () async {
      final repository =
          repositoryWith((request) async => jsonResponse(request, [
                {
                  'id': 'scan-2',
                  'source': 'gallery',
                  'status': 'pending_review',
                  'created_at': '2026-10-05T13:00:00+00:00',
                  'detections': [
                    {'count': 4}
                  ],
                },
              ]));

      final scans = await repository.listPendingScans('user-a');

      expect(requests.single.url.path, '/rest/v1/scans');
      expect(requests.single.url.queryParameters, {
        'select': 'id,source,status,created_at,detections(count)',
        'user_id': 'eq.user-a',
        'status': 'eq.pending_review',
        'order': 'created_at.desc.nullslast,id.asc.nullslast',
      });
      expect(scans.single.detectionCount, 4);
      expect(scans.single.source, 'gallery');
    });
  });

  group('review writes', () {
    test('reviewDetection updates only the two review columns', () async {
      final repository =
          repositoryWith((request) async => jsonResponse(request, [
                {'id': 'det-1'}
              ]));

      await repository.reviewDetection(
        detectionId: 'det-1',
        status: DetectionReviewStatus.corrected,
        resolvedPartNumber: '3023',
      );
      await repository.reviewDetection(
        detectionId: 'det-2',
        status: DetectionReviewStatus.rejected,
        resolvedPartNumber: null,
      );

      expect(requests.map((r) => r.method), ['PATCH', 'PATCH']);
      expect(requests.first.url.path, '/rest/v1/detections');
      expect(requests.first.url.queryParameters,
          {'id': 'eq.det-1', 'select': 'id'});
      expect(jsonDecode(requests.first.body),
          {'review_status': 'corrected', 'resolved_part_number': '3023'});
      expect(jsonDecode(requests.last.body),
          {'review_status': 'rejected', 'resolved_part_number': null});
    });

    test('zero affected rows is not a successful review', () async {
      final repository =
          repositoryWith((request) async => jsonResponse(request, []));
      await expectLater(
        repository.reviewDetection(
          detectionId: 'det-1',
          status: DetectionReviewStatus.accepted,
          resolvedPartNumber: '3003',
        ),
        throwsA(isA<ScanWriteException>()
            .having((e) => e.failure, 'failure', ScanWriteFailure.notEditable)),
      );
    });

    test('cancelScan only moves a pending scan to cancelled', () async {
      final repository =
          repositoryWith((request) async => jsonResponse(request, [
                {'id': 'scan-1'}
              ]));

      await repository.cancelScan('scan-1');

      expect(requests.single.method, 'PATCH');
      expect(requests.single.url.path, '/rest/v1/scans');
      expect(requests.single.url.queryParameters, {
        'id': 'eq.scan-1',
        'status': 'eq.pending_review',
        'select': 'id',
      });
      expect(jsonDecode(requests.single.body), {'status': 'cancelled'});
    });

    test('cancelling a scan that is no longer pending affects no rows',
        () async {
      final repository =
          repositoryWith((request) async => jsonResponse(request, []));
      await expectLater(
        repository.cancelScan('scan-1'),
        throwsA(isA<ScanWriteException>()
            .having((e) => e.failure, 'failure', ScanWriteFailure.notEditable)),
      );
    });

    test('a review refused by the serialization trigger is not editable',
        () async {
      final repository = repositoryWith((request) async => jsonResponse(
            request,
            {
              'code': 'P0001',
              'message': 'scan is not pending review',
              'details': null,
              'hint': null,
            },
            status: 400,
          ));
      await expectLater(
        repository.reviewDetection(
          detectionId: 'det-1',
          status: DetectionReviewStatus.rejected,
          resolvedPartNumber: null,
        ),
        throwsA(isA<ScanWriteException>()
            .having((e) => e.failure, 'failure', ScanWriteFailure.notEditable)),
      );
    });
  });

  group('confirmScan', () {
    Map<String, Object?> row({
      Object? id = 'scan-1',
      Object? movements = 3,
      Object? units = 5,
      Object? already = false,
    }) =>
        {
          'confirmed_scan_id': id,
          'applied_transaction_count': movements,
          'total_quantity_added': units,
          'already_confirmed': already,
        };

    test('calls confirm_scan with only p_scan_id and reads its row', () async {
      final repository =
          repositoryWith((request) async => jsonResponse(request, [row()]));

      final result = await repository.confirmScan('scan-1');

      expect(result.scanId, 'scan-1');
      expect(result.appliedTransactionCount, 3);
      expect(result.totalQuantityAdded, 5);
      expect(result.alreadyConfirmed, isFalse);
      final request = requests.single;
      expect(request.method, 'POST');
      expect(request.url.path, '/rest/v1/rpc/confirm_scan');
      expect(jsonDecode(request.body), {'p_scan_id': 'scan-1'});
    });

    test('reports an already confirmed scan', () async {
      final repository = repositoryWith(
          (request) async => jsonResponse(request, [row(already: true)]));
      expect((await repository.confirmScan('scan-1')).alreadyConfirmed, isTrue);
    });

    test('accepts an all-rejected confirmation with zero counts', () async {
      final repository = repositoryWith((request) async =>
          jsonResponse(request, [row(movements: 0, units: 0)]));
      final result = await repository.confirmScan('scan-1');
      expect(result.appliedTransactionCount, 0);
      expect(result.totalQuantityAdded, 0);
    });

    Future<ScanWriteFailure> confirmFailure(
      Future<http.Response> Function(http.Request request) handler,
    ) async {
      final repository = repositoryWith(handler);
      try {
        await repository.confirmScan('scan-1');
      } on ScanWriteException catch (error) {
        return error.failure;
      }
      fail('confirmScan should have thrown');
    }

    test('a 200 answer that is not exactly one valid row is uncertain',
        () async {
      final answers = <String, Object>{
        'empty object': <String, Object>{},
        'empty list': <Object>[],
        'two rows': [row(), row()],
        'object instead of list': row(),
        'row is not an object': ['scan-1'],
        'missing fields': [
          {'confirmed_scan_id': 'scan-1'}
        ],
        'another scan id': [row(id: 'scan-2')],
        'id is a number': [row(id: 7)],
        'negative movements': [row(movements: -1)],
        'units is a string': [row(units: '5')],
        'units is a double': [row(units: 5.5)],
        'already_confirmed is a string': [row(already: 'true')],
        'already_confirmed is null': [row(already: null)],
      };
      for (final entry in answers.entries) {
        expect(
          await confirmFailure(
              (request) async => jsonResponse(request, entry.value)),
          ScanWriteFailure.uncertain,
          reason: entry.key,
        );
      }
    });

    test('maps confirm_scan errors', () async {
      Future<http.Response> Function(http.Request) pgError(
              String code, String message,
              {int status = 400}) =>
          (request) async => jsonResponse(
                request,
                {
                  'code': code,
                  'message': message,
                  'details': null,
                  'hint': null
                },
                status: status,
              );

      expect(
          await confirmFailure(
              pgError('P0001', 'scan has unreviewed detections')),
          ScanWriteFailure.pendingDetections);
      expect(await confirmFailure(pgError('P0001', 'scan not found')),
          ScanWriteFailure.notEditable);
      expect(
          await confirmFailure(pgError(
              'P0001', 'scan cannot be confirmed from its current status')),
          ScanWriteFailure.notEditable);
      expect(await confirmFailure(pgError('P0001', 'authentication required')),
          ScanWriteFailure.signedOut);
      expect(
          await confirmFailure(
              pgError('42501', 'permission denied', status: 401)),
          ScanWriteFailure.signedOut);
      expect(await confirmFailure(pgError('XX000', 'internal error')),
          ScanWriteFailure.rejected);
      expect(
          await confirmFailure((request) async => http.Response(
              '<html>Gateway timeout</html>', 504,
              request: request)),
          ScanWriteFailure.uncertain);
      expect(
          await confirmFailure(
              (request) async => throw http.ClientException('reset')),
          ScanWriteFailure.uncertain);
    });
  });
}
