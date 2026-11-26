// Offline tests for the aedifica/14 request (M4): the contract verified on
// Roboflow's serverless API, and how HTTP errors, network failures,
// timeouts and unreadable answers are reported. No real request is made.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:camera_test_app/data/detector_client.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

const testKey = 'test-key-not-a-secret';

/// A tiny JPEG-looking payload (SOI marker + bytes that would break if
/// re-encoded, decoded or base64-encoded on the way).
final jpegBytes = Uint8List.fromList(
    [0xFF, 0xD8, 0xFF, 0xE0, 0x00, 0x0D, 0x0A, 0x2D, 0x2D, 0xFF, 0xD9]);

String fixtureText(String name) =>
    File('test/fixtures/roboflow_aedifica14/$name.json').readAsStringSync();

Matcher throwsRequestFailure(DetectorRequestFailure failure, {int? status}) =>
    throwsA(isA<DetectorRequestException>()
        .having((e) => e.failure, 'failure', failure)
        .having((e) => e.statusCode, 'statusCode', status));

void main() {
  group('request contract', () {
    test('targets aedifica/14 on the serverless API without the key in the URL',
        () {
      final uri = detectorRequestUri();
      expect(uri.scheme, 'https');
      expect(uri.host, 'serverless.roboflow.com');
      expect(uri.path, '/aedifica/14');
      expect(uri.queryParameters, {
        // 0–1 scale on this API: 0.5, not 50.
        'confidence': '0.5',
        'overlap': '0.30',
        'format': 'json',
        'disable_active_learning': 'true',
      });
      expect(uri.toString(), isNot(contains('api_key')));
    });

    test(
        'POST with a Bearer key and one multipart "file" part holding the '
        'exact bytes', () {
      final request = buildDetectorRequest(
          apiKey: testKey, imageBytes: jpegBytes, boundary: 'b0undary');

      expect(request.method, 'POST');
      expect(request.url, detectorRequestUri());
      expect(request.headers['Authorization'], 'Bearer $testKey');
      expect(request.headers['Content-Type'],
          'multipart/form-data; boundary=b0undary');
      final expected = <int>[
        ...utf8.encode('--b0undary\r\n'
            'Content-Disposition: form-data; name="file"; filename="image.jpg"\r\n'
            'Content-Type: image/jpeg\r\n\r\n'),
        ...jpegBytes,
        ...utf8.encode('\r\n--b0undary--\r\n'),
      ];
      expect(request.bodyBytes, expected);
      expect(request.url.toString(), isNot(contains(testKey)));
    });

    test('the part type comes from the bytes, which are never changed', () {
      final png = Uint8List.fromList(
          [0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A, 0x00]);
      final other = Uint8List.fromList([0x00, 0x00, 0x00, 0x18, 0x66, 0x74]);
      expect(detectorImageContentType(jpegBytes), 'image/jpeg');
      expect(detectorImageContentType(png), 'image/png');
      expect(detectorImageContentType(other), 'application/octet-stream');

      final body = utf8.decode(
          buildDetectorRequest(apiKey: testKey, imageBytes: png, boundary: 'x')
              .bodyBytes,
          allowMalformed: true);
      expect(body, contains('filename="image.png"'));
      expect(body, contains('Content-Type: image/png'));
    });

    test('each request gets its own random boundary', () {
      final a = buildDetectorRequest(apiKey: testKey, imageBytes: jpegBytes);
      final b = buildDetectorRequest(apiKey: testKey, imageBytes: jpegBytes);
      expect(a.headers['Content-Type'], isNot(b.headers['Content-Type']));
    });
  });

  group('requestDetection', () {
    test('returns the decoded JSON of a real HTTP 200 answer', () async {
      late http.Request sent;
      final client = MockClient((request) async {
        sent = request;
        return http.Response(fixtureText('val_3040_61_three_classes'), 200,
            headers: {'content-type': 'application/json'});
      });

      final json = await requestDetection(
          client: client, apiKey: testKey, imageBytes: jpegBytes);

      expect(json, jsonDecode(fixtureText('val_3040_61_three_classes')));
      expect(sent.url, detectorRequestUri());
      expect(sent.headers['Authorization'], 'Bearer $testKey');
      // The image bytes reach the wire unchanged, as one contiguous run.
      final body = sent.bodyBytes;
      final start = body.indexOf(0xD8) - 1;
      expect(body.sublist(start, start + jpegBytes.length), jpegBytes);
    });

    test('an empty prediction list is still an HTTP 200 result', () async {
      final client = MockClient(
          (_) async => http.Response(fixtureText('IMG_0906_empty'), 200));
      final json = await requestDetection(
          client: client, apiKey: testKey, imageBytes: jpegBytes);
      expect((json as Map)['predictions'], isEmpty);
    });

    for (final status in [400, 401, 403, 404, 413, 429, 500, 503]) {
      test('HTTP $status is reported, not parsed', () async {
        final client = MockClient(
            (_) async => http.Response('{"message":"error"}', status));
        await expectLater(
          requestDetection(
              client: client, apiKey: testKey, imageBytes: jpegBytes),
          throwsRequestFailure(DetectorRequestFailure.http, status: status),
        );
      });
    }

    test('a network failure is reported without the URL', () async {
      final client = MockClient((request) async =>
          throw http.ClientException('Connection failed', request.url));
      await expectLater(
        requestDetection(
            client: client, apiKey: testKey, imageBytes: jpegBytes),
        throwsRequestFailure(DetectorRequestFailure.network),
      );
    });

    test('a request that does not finish in time is a timeout', () async {
      final never = Completer<http.Response>();
      final client = MockClient((_) => never.future);
      await expectLater(
        requestDetection(
          client: client,
          apiKey: testKey,
          imageBytes: jpegBytes,
          timeout: const Duration(milliseconds: 20),
        ),
        throwsRequestFailure(DetectorRequestFailure.timeout),
      );
    });

    test('an unreadable HTTP 200 body is reported', () async {
      final client =
          MockClient((_) async => http.Response('<html>oops</html>', 200));
      await expectLater(
        requestDetection(
            client: client, apiKey: testKey, imageBytes: jpegBytes),
        throwsRequestFailure(DetectorRequestFailure.invalidJson),
      );
    });

    test('no failure message or description contains the key or the URL', () {
      for (final failure in DetectorRequestFailure.values) {
        final e = DetectorRequestException(failure,
            statusCode: failure == DetectorRequestFailure.http ? 401 : null);
        for (final text in [e.message, e.toString()]) {
          expect(text, isNot(contains(testKey)));
          expect(text, isNot(contains('roboflow')));
          expect(text, isNotEmpty);
        }
      }
    });
  });
}
