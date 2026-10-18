// Offline tests for the aedifica/12 request and response parser (M2.4, M4)
// and for the quick scan's per-part counts.

import 'package:camera_test_app/data/catalog_repository.dart';
import 'package:camera_test_app/data/detector_prediction.dart';
import 'package:camera_test_app/ui/home/camera_screen.dart';
import 'package:flutter_test/flutter_test.dart';

/// Shaped like the real aedifica/11 response captured on the Samsung (pixel
/// centre coordinates, a mix of int and double numbers), with the
/// resolved_model.model_id Roboflow actually returns for aedifica/12.
/// The alias is written out here on purpose, not taken from the constant.
Map<String, dynamic> sampleResponse({List<Map<String, dynamic>>? predictions}) {
  return {
    'inference_id': 'test-inference',
    'time': 0.42,
    'image': {'width': 3024, 'height': 4032},
    'predictions': predictions ??
        [
          {
            'x': 1512,
            'y': 2016.5,
            'width': 302.4,
            'height': 403,
            'confidence': 0.91,
            'class': '3003',
            'class_id': 0,
            'detection_id': 'd-1',
          },
          {
            'x': 100.25,
            'y': 4032,
            'width': 50,
            'height': 60.5,
            'confidence': 1,
            'class': '3001',
            'class_id': 1,
            'detection_id': 'd-2',
          },
          {
            'x': 0,
            'y': 0,
            'width': 3024,
            'height': 4032,
            'confidence': 0.0,
            'class': '3003',
            'class_id': 0.0,
            'detection_id': 'd-3',
          },
        ],
    'resolved_model': {
      'model_id': 'jdelvallegalileo/aedifica-12-yolov11m-t1',
    },
  };
}

/// Minimal fixture from the real aedifica/12 response to B_3003.jpg (M4,
/// 2026-10-18): resolved_model, image and both boxes as Roboflow returned
/// them, including the extra 15/3040 box at 0.504. inference_id, time and
/// detection_id are left out; nothing else was changed and it holds no
/// credentials.
Map<String, dynamic> realResponseB3003() => {
      'image': {'width': 4032, 'height': 3024},
      'predictions': [
        {
          'x': 1476.5,
          'y': 1490.0,
          'width': 697.0,
          'height': 710.0,
          'confidence': 0.9024043083190918,
          'class': '3003',
          'class_id': 0,
        },
        {
          'x': 1481.5,
          'y': 1747.5,
          'width': 371.0,
          'height': 219.0,
          'confidence': 0.5036208033561707,
          'class': '3040',
          'class_id': 15,
        },
      ],
      'resolved_model': {
        'model_id': 'jdelvallegalileo/aedifica-12-yolov11m-t1',
        'model_package_id': 'fb1f98b0fe7423b1795a8ad02f6cb9fb',
        'backend': 'onnx',
        'quantization': 'fp32',
      },
    };

Map<String, dynamic> prediction(Map<String, dynamic> overrides) => {
      'x': 10,
      'y': 10,
      'width': 5,
      'height': 5,
      'confidence': 0.5,
      'class': '3003',
      'class_id': 0,
      ...overrides,
    };

Matcher throwsDetectorError(String containing) => throwsA(
      isA<DetectorResponseException>().having(
        (e) => e.message,
        'message',
        contains(containing),
      ),
    );

void main() {
  group('parseDetectorResponse', () {
    test('keeps every prediction, normalized by the response image size', () {
      final result = parseDetectorResponse(sampleResponse());

      expect(result.modelId, 'aedifica/12');
      expect(result.imageWidth, 3024);
      expect(result.imageHeight, 4032);
      expect(result.predictions, hasLength(3));

      final first = result.predictions[0];
      expect(first.classId, 0);
      expect(first.rawClass, '3003');
      expect(first.confidence, 0.91);
      expect(first.bboxX, 1512 / 3024);
      expect(first.bboxY, 2016.5 / 4032);
      expect(first.bboxWidth, 302.4 / 3024);
      expect(first.bboxHeight, 403 / 4032);

      // Edge values are kept as-is (no clamping): centre on the edge,
      // full-size box, zero confidence, integral double class_id.
      final second = result.predictions[1];
      expect(second.bboxY, 1.0);
      expect(second.confidence, 1.0);
      final third = result.predictions[2];
      expect(third.classId, 0);
      expect(third.bboxX, 0.0);
      expect(third.bboxWidth, 1.0);
      expect(third.bboxHeight, 1.0);
      expect(third.confidence, 0.0);
    });

    test('sends create_scan exactly the seven detection fields', () {
      final json =
          parseDetectorResponse(sampleResponse()).predictions.first.toRpcJson();
      expect(json.keys, [
        'class_id',
        'raw_class',
        'confidence',
        'bbox_x',
        'bbox_y',
        'bbox_width',
        'bbox_height',
      ]);
      expect(json['class_id'], isA<int>());
      // No part number is derived from the label on the client.
      expect(json.containsKey('predicted_part_number'), isFalse);
    });

    test('an empty prediction list is a valid result', () {
      final result = parseDetectorResponse(sampleResponse(predictions: []));
      expect(result.predictions, isEmpty);
    });

    test('canonical and served ids are distinct, explicit constants', () {
      expect(persistedDetectorModelId, 'aedifica/12');
      expect(servedDetectorModelId, 'jdelvallegalileo/aedifica-12-yolov11m-t1');
    });

    test('the result carries the canonical id, not the served alias', () {
      final response = sampleResponse();
      final result = parseDetectorResponse(response);
      expect(result.modelId, 'aedifica/12');
      // The received JSON is not rewritten.
      expect(response['resolved_model'],
          {'model_id': 'jdelvallegalileo/aedifica-12-yolov11m-t1'});
    });

    test('accepts only the exact served alias', () {
      for (final other in [
        // The canonical id is not what Roboflow returns: refused.
        'aedifica/12',
        'aedifica/11',
        'aedifica/3',
        'aedifica/120',
        'Aedifica/12',
        ' aedifica/12',
        'lego-brick-detector-xvqkq/12',
        // Variants of the served alias.
        'JDELVALLEGALILEO/AEDIFICA-12-YOLOV11M-T1',
        'jdelvallegalileo/Aedifica-12-yolov11m-t1',
        ' jdelvallegalileo/aedifica-12-yolov11m-t1',
        'jdelvallegalileo/aedifica-12-yolov11m-t1 ',
        'jdelvallegalileo/aedifica-12-yolov11m',
        'jdelvallegalileo/aedifica-12',
        'aedifica-12-yolov11m-t1',
        'jdelvallegalileo/aedifica-12-yolov11m-t1/1',
        'jdelvallegalileo/aedifica-12-yolov11m-t2',
        'jdelvallegalileo/aedifica-11-yolov11m-t1',
        'other/aedifica-12-yolov11m-t1',
        '',
      ]) {
        final response = sampleResponse()
          ..['resolved_model'] = {'model_id': other};
        expect(
          () => parseDetectorResponse(response),
          throwsDetectorError('solo se pueden guardar'),
          reason: other,
        );
      }
    });

    test('rejects a response without its model id', () {
      for (final response in [
        sampleResponse()..remove('resolved_model'),
        sampleResponse()..['resolved_model'] = {'model_id': 12},
        sampleResponse()..['resolved_model'] = 'aedifica/12',
        sampleResponse()
          ..['resolved_model'] = 'jdelvallegalileo/aedifica-12-yolov11m-t1',
        sampleResponse()..['resolved_model'] = <String, dynamic>{},
        sampleResponse()..['resolved_model'] = {'model_package_id': 'x'},
        sampleResponse()..['resolved_model'] = null,
      ]) {
        expect(
          () => parseDetectorResponse(response),
          throwsDetectorError('qué modelo'),
          reason: '${response['resolved_model']}',
        );
      }
    });

    test('keeps residual and inconsistent pairs as raw evidence', () {
      // The parser never filters: the registry decides what is recognised,
      // and unrecognised boxes stay for review.
      final result = parseDetectorResponse(
        sampleResponse(
          predictions: [
            prediction({'class_id': 15, 'class': '3040'}),
            prediction({'class_id': 2, 'class': 'cat'}),
            prediction({'class_id': 15, 'class': '3001'}),
          ],
        ),
      );
      expect(
        [for (final p in result.predictions) '${p.classId}/${p.rawClass}'],
        ['15/3040', '2/cat', '15/3001'],
      );
    });

    test('requires the image dimensions from the response', () {
      expect(
        () => parseDetectorResponse(sampleResponse()..remove('image')),
        throwsDetectorError('dimensiones'),
      );
      for (final image in [
        {'width': 0, 'height': 4032},
        {'width': 3024},
        {'width': '3024', 'height': 4032},
        {'width': 3024.5, 'height': 4032},
        {'width': double.infinity, 'height': 4032},
      ]) {
        expect(
          () => parseDetectorResponse(sampleResponse()..['image'] = image),
          throwsDetectorError('dimensiones'),
          reason: '$image',
        );
      }
    });

    test('requires a predictions list', () {
      expect(
        () => parseDetectorResponse(sampleResponse()..remove('predictions')),
        throwsDetectorError('predicciones'),
      );
      expect(
        () => parseDetectorResponse('not json'),
        throwsDetectorError('formato'),
      );
    });

    test('one malformed prediction makes the whole result unsavable', () {
      final cases = <String, Map<String, dynamic>>{
        'class_id': prediction({})..remove('class_id'),
        'class_id no válido': prediction({'class_id': 1.5}),
        'negative class_id': prediction({'class_id': -1}),
        'string class_id': prediction({'class_id': '0'}),
        'clase detectada': prediction({'class': '  '}),
        'missing class': prediction({})..remove('class'),
        'confianza': prediction({'confidence': 1.2}),
        'string confidence': prediction({'confidence': '0.5'}),
        'caja completa': prediction({})..remove('height'),
        'infinite x': prediction({'x': double.infinity}),
        'NaN y': prediction({'y': double.nan}),
        'negative x': prediction({'x': -0.5}),
        'x past width': prediction({'x': 3024.5}),
        'zero width': prediction({'width': 0}),
        'too wide': prediction({'width': 3025}),
        'negative height': prediction({'height': -3}),
      };
      for (final entry in cases.entries) {
        final response = sampleResponse(
          predictions: [
            prediction({}),
            entry.value,
            prediction({'class_id': 1, 'class': '3001'}),
          ],
        );
        expect(
          () => parseDetectorResponse(response),
          throwsDetectorError('La predicción 2'),
          reason: entry.key,
        );
      }
    });

    test('a prediction that is not an object is rejected, not skipped', () {
      final response = sampleResponse()..['predictions'] = [prediction({}), 42];
      expect(
        () => parseDetectorResponse(response),
        throwsDetectorError('La predicción 2'),
      );
    });
  });

  group('real aedifica/12 response (B_3003.jpg)', () {
    test('passes the parser with every box kept as returned', () {
      final response = realResponseB3003();
      final result = parseDetectorResponse(response);

      expect(result.modelId, 'aedifica/12');
      expect(result.imageWidth, 4032);
      expect(result.imageHeight, 3024);
      expect(
        [
          for (final p in result.predictions)
            [p.classId, p.rawClass, p.confidence]
        ],
        [
          [0, '3003', 0.9024043083190918],
          [15, '3040', 0.5036208033561707],
        ],
      );
      final extra = result.predictions[1];
      expect(extra.bboxX, 1481.5 / 4032);
      expect(extra.bboxY, 1747.5 / 3024);
      expect(extra.bboxWidth, 371.0 / 4032);
      expect(extra.bboxHeight, 219.0 / 3024);
      // The received JSON is left as it was.
      expect(response, realResponseB3003());
    });

    test(
        'the quick scan still counts the extra 3040 box the detector '
        'returned on a lone 3003', () {
      // A detector error, not hidden: one real 3003 counts as 3003 + 3040.
      expect(countDetectedClasses(realResponseB3003()), {'3003': 1, '3040': 1});
    });
  });

  group('detector request', () {
    test('targets aedifica/12 with the REST confidence on a 0-100 scale', () {
      final uri = detectorRequestUri('test-key');
      expect(uri.scheme, 'https');
      expect(uri.host, 'detect.roboflow.com');
      expect(uri.path, '/aedifica/12');
      expect(uri.queryParameters, {
        'api_key': 'test-key',
        'confidence': '50',
        'format': 'json',
      });
      // 50 means 50 %, not 0.5 %.
      expect(detectorRequestConfidencePercent, 50);
    });
  });

  group('quick scan counts', () {
    test('counts only the supported class_id/label pairs', () {
      final response = sampleResponse(
        predictions: [
          prediction({'class_id': 0, 'class': '3003'}),
          prediction({'class_id': 1, 'class': '3001'}),
          prediction({'class_id': 1, 'class': '3001'}),
          prediction({'class_id': 15, 'class': '3040'}),
          prediction({'class_id': 15.0, 'class': '3040'}),
        ],
      );
      expect(countDetectedClasses(response), {'3003': 1, '3001': 2, '3040': 2});
    });

    test('skips residual outputs and inconsistent pairs', () {
      final response = sampleResponse(
        predictions: [
          for (var id = 2; id <= 14; id++)
            prediction({'class_id': id, 'class': 'cat'}),
          prediction({'class_id': 2, 'class': '3040'}),
          prediction({'class_id': 15, 'class': '3001'}),
          prediction({'class_id': 0, 'class': '3001'}),
          prediction({'class_id': 1, 'class': '3003'}),
          prediction({'class_id': 16, 'class': '3040'}),
        ],
      );
      expect(countDetectedClasses(response), isEmpty);
    });

    test('skips missing or invalid fields instead of failing', () {
      final response = sampleResponse()
        ..['predictions'] = <Object?>[
          prediction({})..remove('class_id'),
          prediction({})..remove('class'),
          prediction({'class_id': '0'}),
          prediction({'class_id': 0.5}),
          prediction({'class_id': -1}),
          prediction({'class_id': double.nan}),
          prediction({'class_id': double.infinity}),
          prediction({'class': 3003}),
          prediction({'class': ' 3003'}),
          42,
          null,
          prediction({'class_id': 1, 'class': '3001'}),
        ];
      expect(countDetectedClasses(response), {'3001': 1});
    });

    test('a malformed or empty response counts nothing', () {
      expect(countDetectedClasses({'predictions': []}), isEmpty);
      expect(countDetectedClasses(<String, dynamic>{}), isEmpty);
      expect(countDetectedClasses({'predictions': 'none'}), isEmpty);
      expect(countDetectedClasses([1, 2]), isEmpty);
      expect(countDetectedClasses(null), isEmpty);
    });

    test('still counts responses the parser refuses to save', () {
      final response = sampleResponse()
        ..['resolved_model'] = {'model_id': 'aedifica/11'};
      expect(() => parseDetectorResponse(response), throwsA(anything));
      expect(countDetectedClasses(response), {'3003': 2, '3001': 1});
    });

    test('residual labels never make a build compatible', () {
      const slopes = CatalogBuild(
        id: 'b4',
        legacyId: 4,
        name: 'Slopes',
        description: '',
        coverImagePath: null,
        manualPath: null,
        sourceUrl: null,
        totalPieces: 2,
        hasBom: true,
        requirements: [
          CatalogPartRequirement(
            partNumber: '3040',
            name: 'Slope Brick 2 x 1',
            imagePath: null,
            quantityRequired: 2,
          ),
        ],
      );
      List<CatalogBuild> compatible(List<Map<String, dynamic>> predictions) =>
          CatalogRepository.findCompatibleBuilds(
            builds: [slopes],
            availableQuantities: countDetectedClasses(
              sampleResponse(predictions: predictions),
            ),
          );

      // Two "3040" boxes, but one is residual output 2: not enough.
      expect(
        compatible([
          prediction({'class_id': 15, 'class': '3040'}),
          prediction({'class_id': 2, 'class': '3040'}),
        ]),
        isEmpty,
      );
      expect(
        compatible([
          prediction({'class_id': 15, 'class': '3040'}),
          prediction({'class_id': 15, 'class': '3040'}),
          prediction({'class_id': 3, 'class': 'tv'}),
        ]),
        [slopes],
      );
    });
  });
}
