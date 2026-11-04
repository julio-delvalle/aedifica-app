// Offline tests for the aedifica/13 response parser (M2.4, M4) and for the
// quick scan's per-part counts. Real responses live in
// test/fixtures/roboflow_aedifica13 (see its README).

import 'dart:convert';
import 'dart:io';

import 'package:camera_test_app/data/catalog_repository.dart';
import 'package:camera_test_app/data/detector_prediction.dart';
import 'package:camera_test_app/ui/scan/photo_scan_page.dart';
import 'package:flutter_test/flutter_test.dart';

/// The resolved_model.model_id Roboflow actually returns for aedifica/13,
/// written out here on purpose rather than taken from the constant.
const servedAlias = 'jdelvallegalileo/aedifica-13-yolo26l-t1';

/// Shaped like the real responses (pixel centre coordinates, a mix of int
/// and double numbers) to exercise edge values.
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
    'resolved_model': {'model_id': servedAlias},
  };
}

/// One real aedifica/13 response, exactly as saved.
Map<String, dynamic> fixture(String name) => jsonDecode(
        File('test/fixtures/roboflow_aedifica13/$name.json').readAsStringSync())
    as Map<String, dynamic>;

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

      expect(result.modelId, 'aedifica/13');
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

    test('canonical id, served alias and taxonomy are explicit constants', () {
      expect(persistedDetectorModelId, 'aedifica/13');
      expect(servedDetectorModelId, servedAlias);
      expect(detectorTaxonomy, {0: '3003', 1: '3001', 2: '3040'});
    });

    test('the result carries the canonical id, not the served alias', () {
      final response = sampleResponse();
      final result = parseDetectorResponse(response);
      expect(result.modelId, 'aedifica/13');
      // The received JSON is not rewritten.
      expect(response['resolved_model'], {'model_id': servedAlias});
    });

    test('accepts only the exact served alias', () {
      for (final other in [
        // The canonical id is not what Roboflow returns: refused.
        'aedifica/13',
        'aedifica/12',
        'aedifica/11',
        // The previous model's alias.
        'jdelvallegalileo/aedifica-12-yolov11m-t1',
        // Variants of the served alias.
        'JDELVALLEGALILEO/AEDIFICA-13-YOLO26L-T1',
        'jdelvallegalileo/Aedifica-13-yolo26l-t1',
        ' jdelvallegalileo/aedifica-13-yolo26l-t1',
        'jdelvallegalileo/aedifica-13-yolo26l-t1 ',
        'jdelvallegalileo/aedifica-13-yolo26l',
        'jdelvallegalileo/aedifica-13',
        'aedifica-13-yolo26l-t1',
        'jdelvallegalileo/aedifica-13-yolo26l-t1/1',
        'jdelvallegalileo/aedifica-13-yolo26l-t2',
        'jdelvallegalileo/aedifica-13-yolo26m-t1',
        'other/aedifica-13-yolo26l-t1',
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
        sampleResponse()..['resolved_model'] = {'model_id': 13},
        sampleResponse()..['resolved_model'] = servedAlias,
        sampleResponse()..['resolved_model'] = <String, dynamic>{},
        sampleResponse()
          ..['resolved_model'] = {
            'model_package_id': 'b52f1abcfce2895b9ec8b010689e3317',
          },
        sampleResponse()..['resolved_model'] = null,
      ]) {
        expect(
          () => parseDetectorResponse(response),
          throwsDetectorError('qué modelo'),
          reason: '${response['resolved_model']}',
        );
      }
    });

    test('rejects any class_id/label pair outside the aedifica/13 taxonomy',
        () {
      for (final pair in <Map<String, dynamic>>[
        {'class_id': 15, 'class': '3040'}, // aedifica/12's id for 3040
        {'class_id': 2, 'class': '3003'},
        {'class_id': 2, 'class': '3001'},
        {'class_id': 0, 'class': '3001'},
        {'class_id': 1, 'class': '3003'},
        {'class_id': 0, 'class': '3040'},
        {'class_id': 3, 'class': '3003'},
        {'class_id': 2, 'class': 'cat'},
        {'class_id': 1, 'class': ' 3001'},
      ]) {
        final response = sampleResponse(
          predictions: [prediction({}), prediction(pair)],
        );
        expect(
          () => parseDetectorResponse(response),
          throwsDetectorError('no pertenece a aedifica/13'),
          reason: '$pair',
        );
      }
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

  group('real aedifica/13 responses', () {
    for (final (name, classId, part, confidence, box) in [
      (
        'IMG_0877_3001',
        1,
        '3001',
        0.9462851881980896,
        [1741.0, 2166.0, 620.0, 348.0]
      ),
      (
        'IMG_0885_3003',
        0,
        '3003',
        0.9026668667793274,
        [1565.5, 1686.5, 345.0, 299.0]
      ),
      (
        'IMG_0893_3040',
        2,
        '3040',
        0.9343965649604797,
        [1509.0, 2022.5, 352.0, 177.0]
      ),
    ]) {
      test('$name: one $classId/"$part" box, kept exactly as returned', () {
        final response = fixture(name);
        final result = parseDetectorResponse(response);

        expect(result.modelId, 'aedifica/13');
        expect([result.imageWidth, result.imageHeight], [3024, 4032]);
        expect(result.predictions, hasLength(1));
        final p = result.predictions.single;
        expect(
            [p.classId, p.rawClass, p.confidence], [classId, part, confidence]);
        expect(p.bboxX, box[0] / 3024);
        expect(p.bboxY, box[1] / 4032);
        expect(p.bboxWidth, box[2] / 3024);
        expect(p.bboxHeight, box[3] / 4032);
        // The received JSON is left as it was.
        expect(response, fixture(name));
        expect(countDetectedClasses(response), {part: 1});
      });
    }

    test('an empty real response is valid and counts nothing', () {
      final response = fixture('IMG_0906_empty');
      final result = parseDetectorResponse(response);
      expect(result.modelId, 'aedifica/13');
      expect(result.predictions, isEmpty);
      expect(countDetectedClasses(response), isEmpty);
    });

    test(
        'an unsupported piece reported as 3003 is kept and counted, not '
        'rejected (no Unknown rejection exists)', () {
      // IMG_0902 is a 4032 plate; the detector calls it 3003 at 0.89. The
      // response is valid, so it reaches review; no threshold hides it.
      final response = fixture('IMG_0902_unknown_as_3003');
      final result = parseDetectorResponse(response);
      expect(
        [
          for (final p in result.predictions) [p.classId, p.rawClass]
        ],
        [
          [0, '3003'],
        ],
      );
      expect(countDetectedClasses(response), {'3003': 1});
    });

    test('a real response with another model id is refused', () {
      final response = fixture('IMG_0877_3001');
      (response['resolved_model'] as Map)['model_id'] =
          'jdelvallegalileo/aedifica-12-yolov11m-t1';
      expect(
        () => parseDetectorResponse(response),
        throwsDetectorError('solo se pueden guardar'),
      );
    });

    test('a real response with an inconsistent class_id/label pair is refused',
        () {
      final response = fixture('IMG_0893_3040');
      ((response['predictions'] as List).single as Map)['class_id'] = 15;
      expect(
        () => parseDetectorResponse(response),
        throwsDetectorError('no pertenece a aedifica/13'),
      );
    });
  });

  group('quick scan counts', () {
    test('counts only the aedifica/13 class_id/label pairs', () {
      final response = sampleResponse(
        predictions: [
          prediction({'class_id': 0, 'class': '3003'}),
          prediction({'class_id': 1, 'class': '3001'}),
          prediction({'class_id': 1, 'class': '3001'}),
          prediction({'class_id': 2, 'class': '3040'}),
          prediction({'class_id': 2.0, 'class': '3040'}),
        ],
      );
      expect(countDetectedClasses(response), {'3003': 1, '3001': 2, '3040': 2});
    });

    test('skips pairs outside the taxonomy', () {
      final response = sampleResponse(
        predictions: [
          prediction({'class_id': 15, 'class': '3040'}),
          prediction({'class_id': 2, 'class': 'cat'}),
          prediction({'class_id': 2, 'class': '3001'}),
          prediction({'class_id': 0, 'class': '3001'}),
          prediction({'class_id': 1, 'class': '3003'}),
          prediction({'class_id': 3, 'class': '3040'}),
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
        ..['resolved_model'] = {'model_id': 'aedifica/12'};
      expect(() => parseDetectorResponse(response), throwsA(anything));
      expect(countDetectedClasses(response), {'3003': 2, '3001': 1});
    });

    test('pairs outside the taxonomy never make a build compatible', () {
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

      // Two "3040" boxes, but one uses aedifica/12's id 15: not enough.
      expect(
        compatible([
          prediction({'class_id': 2, 'class': '3040'}),
          prediction({'class_id': 15, 'class': '3040'}),
        ]),
        isEmpty,
      );
      expect(
        compatible([
          prediction({'class_id': 2, 'class': '3040'}),
          prediction({'class_id': 2, 'class': '3040'}),
        ]),
        [slopes],
      );
    });
  });
}
