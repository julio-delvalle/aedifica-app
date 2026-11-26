// Offline tests for the aedifica/14 response parser (M2.4, M4) and for the
// quick scan's per-part counts. Real responses, stored unmodified:
// test/fixtures/roboflow_aedifica14 (accepted) and
// test/fixtures/roboflow_aedifica13 (refused for new scans). See their
// READMEs for provenance. Offline: nothing here calls Roboflow.

import 'dart:convert';
import 'dart:io';

import 'package:camera_test_app/data/catalog_repository.dart';
import 'package:camera_test_app/data/detector_prediction.dart';
import 'package:camera_test_app/ui/scan/photo_scan_page.dart';
import 'package:flutter_test/flutter_test.dart';

/// The resolved_model.model_id Roboflow returns for aedifica/14, written out
/// here on purpose rather than taken from the constant.
const servedAlias = 'jdelvallegalileo/aedifica-14-yolo26l-t1';

/// The alias of the previous detector, aedifica/13 (in the saved fixtures).
const previousAlias = 'jdelvallegalileo/aedifica-13-yolo26l-t1';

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

/// One real aedifica/14 response, exactly as saved.
Map<String, dynamic> fixture14(String name) => jsonDecode(
        File('test/fixtures/roboflow_aedifica14/$name.json').readAsStringSync())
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

      expect(result.modelId, 'aedifica/14');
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
      expect(persistedDetectorModelId, 'aedifica/14');
      expect(detectorModelVersion, '14');
      expect(servedDetectorModelId, servedAlias);
      expect(detectorTaxonomy, {0: '3003', 1: '3001', 2: '3040'});
    });

    test('the result carries the canonical id, not the served alias', () {
      final response = sampleResponse();
      final result = parseDetectorResponse(response);
      expect(result.modelId, 'aedifica/14');
      // The received JSON is not rewritten.
      expect(response['resolved_model'], {'model_id': servedAlias});
    });

    test('accepts only the exact served alias', () {
      for (final other in [
        // The canonical id is not what Roboflow returns: refused.
        'aedifica/14',
        'aedifica/13',
        'aedifica/12',
        'aedifica/11',
        // The previous models' aliases.
        previousAlias,
        'jdelvallegalileo/aedifica-12-yolov11m-t1',
        // Variants of the served alias.
        'JDELVALLEGALILEO/AEDIFICA-14-YOLO26L-T1',
        'jdelvallegalileo/Aedifica-14-yolo26l-t1',
        ' jdelvallegalileo/aedifica-14-yolo26l-t1',
        'jdelvallegalileo/aedifica-14-yolo26l-t1 ',
        'jdelvallegalileo/aedifica-14-yolo26l',
        'jdelvallegalileo/aedifica-14',
        'aedifica-14-yolo26l-t1',
        'jdelvallegalileo/aedifica-14-yolo26l-t1/1',
        'jdelvallegalileo/aedifica-14-yolo26l-t2',
        'jdelvallegalileo/aedifica-14-yolo26m-t1',
        'jdelvallegalileo/aedifica-15-yolo26l-t1',
        'other/aedifica-14-yolo26l-t1',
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
        sampleResponse()..['resolved_model'] = {'model_id': 14},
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

    test('rejects any class_id/label pair outside the aedifica/14 taxonomy',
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
          throwsDetectorError('no pertenece a aedifica/14'),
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
    for (final name in [
      'IMG_0877_3001',
      'IMG_0885_3003',
      'IMG_0893_3040',
      'IMG_0906_empty',
      'IMG_0902_unknown_as_3003',
    ]) {
      test('$name as saved (/13 alias) can no longer be stored', () {
        final response = fixture(name);
        expect(
          () => parseDetectorResponse(response),
          throwsDetectorError(
              'proviene del modelo $previousAlias; solo se pueden guardar '
              'resultados de aedifica/14'),
        );
        // The refused JSON is not modified by the attempt.
        expect(response, fixture(name));
      });
    }
  });

  group('real aedifica/14 responses', () {
    const names = [
      'IMG_0906_empty',
      'IMG_0885_3003',
      'val_3040_61_three_classes',
    ];

    for (final name in names) {
      test('$name comes from the exact served alias and is accepted', () {
        final response = fixture14(name);
        expect((response['resolved_model'] as Map)['model_id'], servedAlias);
        final result = parseDetectorResponse(response);
        expect(result.modelId, 'aedifica/14');
        // The received JSON is left as it was.
        expect(response, fixture14(name));
        // Every box is kept, normalized by the response's own image size.
        final raw = response['predictions'] as List;
        expect(result.predictions, hasLength(raw.length));
        for (var i = 0; i < raw.length; i++) {
          final r = raw[i] as Map;
          final p = result.predictions[i];
          expect([p.classId, p.rawClass, p.confidence],
              [r['class_id'], r['class'], r['confidence']]);
          expect(p.bboxX, (r['x'] as num) / result.imageWidth);
          expect(p.bboxY, (r['y'] as num) / result.imageHeight);
          expect(p.bboxWidth, (r['width'] as num) / result.imageWidth);
          expect(p.bboxHeight, (r['height'] as num) / result.imageHeight);
        }
      });
    }

    test('an empty real response is valid and counts nothing', () {
      final response = fixture14('IMG_0906_empty');
      final result = parseDetectorResponse(response);
      expect([result.imageWidth, result.imageHeight], [3024, 4032]);
      expect(result.predictions, isEmpty);
      expect(countDetectedClasses(response), isEmpty);
    });

    test('IMG_0885: one 0/"3003" box, kept exactly as returned', () {
      final response = fixture14('IMG_0885_3003');
      final p = parseDetectorResponse(response).predictions.single;
      expect([p.classId, p.rawClass, p.confidence],
          [0, '3003', 0.8845643997192383]);
      expect(p.bboxX, 1587.5 / 3024);
      expect(p.bboxY, 1690.0 / 4032);
      expect(p.bboxWidth, 299.0 / 3024);
      expect(p.bboxHeight, 306.0 / 4032);
      expect(countDetectedClasses(response), {'3003': 1});
    });

    test('3040_61: 18 boxes over the three classes, landscape image', () {
      final response = fixture14('val_3040_61_three_classes');
      final result = parseDetectorResponse(response);
      expect([result.imageWidth, result.imageHeight], [4032, 3024]);
      expect(result.predictions, hasLength(18));
      expect(
        {for (final p in result.predictions) '${p.classId}/${p.rawClass}'},
        {'0/3003', '1/3001', '2/3040'},
      );
      final first = result.predictions.first;
      expect([first.classId, first.rawClass, first.confidence],
          [2, '3040', 0.9499102234840393]);
      expect(first.bboxX, 2146.0 / 4032);
      expect(first.bboxY, 1976.5 / 3024);
      expect(countDetectedClasses(response), {'3003': 6, '3001': 6, '3040': 6});
      // Each box goes to create_scan with exactly the seven fields.
      for (final p in result.predictions) {
        expect(p.toRpcJson().keys, hasLength(7));
      }
    });

    test('a real /14 response under any other alias is refused', () {
      for (final other in [
        previousAlias,
        'aedifica/14',
        'jdelvallegalileo/aedifica-12-yolov11m-t1'
      ]) {
        final response = fixture14('IMG_0885_3003');
        (response['resolved_model'] as Map)['model_id'] = other;
        expect(
          () => parseDetectorResponse(response),
          throwsDetectorError('solo se pueden guardar'),
          reason: other,
        );
      }
    });

    test(
        'a real /14 response with an inconsistent class_id/label pair is '
        'refused', () {
      final response = fixture14('val_3040_61_three_classes');
      ((response['predictions'] as List).first as Map)['class_id'] = 15;
      expect(
        () => parseDetectorResponse(response),
        throwsDetectorError('no pertenece a aedifica/14'),
      );
    });
  });

  group('quick scan counts', () {
    test('counts only the aedifica/14 class_id/label pairs', () {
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
