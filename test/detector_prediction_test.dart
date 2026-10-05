// Offline tests for the aedifica/11 response parser (M2.4) and for the quick
// scan's per-class counts, which must stay exactly as before.

import 'package:camera_test_app/data/detector_prediction.dart';
import 'package:camera_test_app/ui/home/camera_screen.dart';
import 'package:flutter_test/flutter_test.dart';

/// Shaped like the real aedifica/11 response captured on the Samsung:
/// pixel centre coordinates, a mix of int and double numbers.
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
    'resolved_model': {'model_id': 'aedifica/11'},
  };
}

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

      expect(result.modelId, 'aedifica/11');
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

    test('rejects responses from another model', () {
      final response = sampleResponse()
        ..['resolved_model'] = {'model_id': 'aedifica/12'};
      expect(() => parseDetectorResponse(response),
          throwsDetectorError('aedifica/12'));
    });

    test('rejects a response without its model id', () {
      final response = sampleResponse()..remove('resolved_model');
      expect(() => parseDetectorResponse(response),
          throwsDetectorError('qué modelo'));
    });

    test('requires the image dimensions from the response', () {
      expect(() => parseDetectorResponse(sampleResponse()..remove('image')),
          throwsDetectorError('dimensiones'));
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
          throwsDetectorError('predicciones'));
      expect(() => parseDetectorResponse('not json'),
          throwsDetectorError('formato'));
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
        final response = sampleResponse(predictions: [
          prediction({}),
          entry.value,
          prediction({'class_id': 1, 'class': '3001'}),
        ]);
        expect(
          () => parseDetectorResponse(response),
          throwsDetectorError('La predicción 2'),
          reason: entry.key,
        );
      }
    });

    test('a prediction that is not an object is rejected, not skipped', () {
      final response = sampleResponse()..['predictions'] = [prediction({}), 42];
      expect(() => parseDetectorResponse(response),
          throwsDetectorError('La predicción 2'));
    });
  });

  group('quick scan counts (unchanged)', () {
    test('counts per detected class exactly as before', () {
      expect(countDetectedClasses(sampleResponse()), {'3003': 2, '3001': 1});
    });

    test('still counts responses the parser refuses to save', () {
      final response = sampleResponse()
        ..['resolved_model'] = {'model_id': 'aedifica/12'};
      expect(() => parseDetectorResponse(response), throwsA(anything));
      expect(countDetectedClasses(response), {'3003': 2, '3001': 1});
      expect(countDetectedClasses({'predictions': []}), isEmpty);
    });
  });
}
