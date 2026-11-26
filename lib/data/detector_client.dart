import 'dart:async';
import 'dart:convert';
import 'dart:math';
import 'dart:typed_data';

import 'package:camera_test_app/data/detector_prediction.dart';
import 'package:http/http.dart' as http;

/// Query parameters of the request, verified against aedifica/13 (M4,
/// 2026-10-22) and kept unchanged for aedifica/14. On this serverless API
/// `confidence` is on a 0–1 scale: 0.5 is a provisional cut-off, not a
/// calibrated threshold or an Unknown rejection.
/// `overlap` is the same-class box merge limit. Active learning is disabled so
/// that user photos are not added to the Roboflow project.
const Map<String, String> detectorRequestParameters = {
  'confidence': '0.5',
  'overlap': '0.30',
  'format': 'json',
  'disable_active_learning': 'true',
};

/// Upper bound for the whole request, upload and response included. The 30
/// photos evaluated took 4–21 s each from a desktop connection.
const Duration detectorRequestTimeout = Duration(seconds: 60);

/// The inference endpoint for [persistedDetectorModelId]. It carries no
/// credentials: the key travels in the Authorization header.
Uri detectorRequestUri() => Uri.https('serverless.roboflow.com',
    '/$persistedDetectorModelId', detectorRequestParameters);

/// Why a detector request produced no usable JSON. Nothing here contains the
/// URL, the headers, the key or the response body.
enum DetectorRequestFailure { timeout, network, http, invalidJson }

class DetectorRequestException implements Exception {
  const DetectorRequestException(this.failure, {this.statusCode});

  final DetectorRequestFailure failure;

  /// Set for [DetectorRequestFailure.http].
  final int? statusCode;

  /// User-facing (Spanish).
  String get message {
    switch (failure) {
      case DetectorRequestFailure.timeout:
        return 'El detector no respondió a tiempo. Inténtalo de nuevo.';
      case DetectorRequestFailure.network:
        return 'No se pudo conectar con el detector. Revisa tu conexión.';
      case DetectorRequestFailure.http:
        return 'El detector respondió con un error (HTTP $statusCode).';
      case DetectorRequestFailure.invalidJson:
        return 'La respuesta del detector no se pudo leer.';
    }
  }

  @override
  String toString() => 'DetectorRequestException(${failure.name}'
      '${statusCode == null ? '' : ', HTTP $statusCode'})';
}

/// MIME type of the photo, from its first bytes (not its file name). The
/// bytes themselves are sent unchanged.
String detectorImageContentType(Uint8List bytes) {
  if (bytes.length >= 3 &&
      bytes[0] == 0xFF &&
      bytes[1] == 0xD8 &&
      bytes[2] == 0xFF) {
    return 'image/jpeg';
  }
  if (bytes.length >= 8 &&
      bytes[0] == 0x89 &&
      bytes[1] == 0x50 &&
      bytes[2] == 0x4E &&
      bytes[3] == 0x47) {
    return 'image/png';
  }
  return 'application/octet-stream';
}

/// The verified request: POST, `Authorization: Bearer <apiKey>` and a
/// multipart/form-data body whose single `file` part holds [imageBytes]
/// exactly as captured (no resizing, re-encoding or base64).
http.Request buildDetectorRequest({
  required String apiKey,
  required Uint8List imageBytes,
  String? boundary,
}) {
  final b = boundary ?? _randomBoundary();
  final type = detectorImageContentType(imageBytes);
  final fileName = switch (type) {
    'image/jpeg' => 'image.jpg',
    'image/png' => 'image.png',
    _ => 'image',
  };
  final body = BytesBuilder(copy: false)
    ..add(utf8.encode('--$b\r\n'
        'Content-Disposition: form-data; name="file"; filename="$fileName"\r\n'
        'Content-Type: $type\r\n\r\n'))
    ..add(imageBytes)
    ..add(utf8.encode('\r\n--$b--\r\n'));
  return http.Request('POST', detectorRequestUri())
    ..headers['Authorization'] = 'Bearer $apiKey'
    ..headers['Content-Type'] = 'multipart/form-data; boundary=$b'
    ..bodyBytes = body.takeBytes();
}

/// Sends [imageBytes] to the detector and returns the decoded JSON of an
/// HTTP 200 answer, unvalidated (see [parseDetectorResponse]). Throws
/// [DetectorRequestException] otherwise; never retries.
Future<Object?> requestDetection({
  required http.Client client,
  required String apiKey,
  required Uint8List imageBytes,
  Duration timeout = detectorRequestTimeout,
}) async {
  final request = buildDetectorRequest(apiKey: apiKey, imageBytes: imageBytes);
  final http.Response response;
  try {
    response = await client
        .send(request)
        .then(http.Response.fromStream)
        .timeout(timeout);
  } on TimeoutException {
    throw const DetectorRequestException(DetectorRequestFailure.timeout);
  } catch (_) {
    // http's ClientException messages include the URI; nothing is kept.
    throw const DetectorRequestException(DetectorRequestFailure.network);
  }
  if (response.statusCode != 200) {
    throw DetectorRequestException(DetectorRequestFailure.http,
        statusCode: response.statusCode);
  }
  try {
    return jsonDecode(utf8.decode(response.bodyBytes));
  } on FormatException {
    throw const DetectorRequestException(DetectorRequestFailure.invalidJson);
  }
}

String _randomBoundary() {
  final random = Random.secure();
  return 'aedifica-${List.generate(16, (_) => random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
}
