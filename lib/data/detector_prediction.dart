/// One bounding-box prediction from the persisted detector, normalized the
/// way public.detections stores it: (bboxX, bboxY) is the box centre and
/// every coordinate is a fraction of the image size.
class DetectorPrediction {
  final int classId;
  final String rawClass;
  final double confidence;
  final double bboxX;
  final double bboxY;
  final double bboxWidth;
  final double bboxHeight;

  const DetectorPrediction({
    required this.classId,
    required this.rawClass,
    required this.confidence,
    required this.bboxX,
    required this.bboxY,
    required this.bboxWidth,
    required this.bboxHeight,
  });

  /// Exactly the fields public.create_scan accepts for one detection.
  Map<String, Object> toRpcJson() => {
        'class_id': classId,
        'raw_class': rawClass,
        'confidence': confidence,
        'bbox_x': bboxX,
        'bbox_y': bboxY,
        'bbox_width': bboxWidth,
        'bbox_height': bboxHeight,
      };
}

/// Every individual prediction of one detector response, plus the image size
/// its pixel coordinates refer to.
class DetectorResult {
  /// Aedifica's canonical id of the detector ([persistedDetectorModelId]),
  /// not the `resolved_model.model_id` Roboflow returned.
  final String modelId;
  final int imageWidth;
  final int imageHeight;
  final List<DetectorPrediction> predictions;

  const DetectorResult({
    required this.modelId,
    required this.imageWidth,
    required this.imageHeight,
    required this.predictions,
  });
}

/// The response can't be stored as-is. [message] is user-facing (Spanish)
/// and never contains the raw response.
class DetectorResponseException implements Exception {
  const DetectorResponseException(this.message);

  final String message;

  @override
  String toString() => 'DetectorResponseException($message)';
}

/// Roboflow project and version of the detector the app calls (M4: the
/// recovered YOLO11m published as aedifica/12). scan_repository looks the
/// same pair up in public.detector_models.
const String detectorModelName = 'aedifica';
const String detectorModelVersion = '12';

/// The only detector whose scans are persisted, by Aedifica's canonical id:
/// the endpoint path and the public.detector_models entry. Its classes and
/// their parts live in public.detector_classes; the persisted flow never maps
/// labels to parts on the client.
const String persistedDetectorModelId =
    '$detectorModelName/$detectorModelVersion';

/// The `resolved_model.model_id` Roboflow returns for requests to
/// [persistedDetectorModelId]. It is not the same string: Roboflow serves
/// the custom weights uploaded as aedifica/12 under this internal alias, as
/// observed in five real responses (M4, 2026-10-18). Compared exactly; any
/// other value, including the canonical id, is refused until reviewed.
const String servedDetectorModelId = 'jdelvallegalileo/aedifica-12-yolov11m-t1';

/// Provisional REST cut-off sent as the `confidence` query parameter, which
/// Roboflow's hosted API reads on a 0–100 scale. Received confidences stay
/// on 0–1. Not a calibrated threshold and not an Unknown rejection.
const int detectorRequestConfidencePercent = 50;

/// The hosted-inference request for [persistedDetectorModelId]. The key is
/// a query parameter, so this URI must never be logged.
Uri detectorRequestUri(String apiKey) =>
    Uri.parse('https://detect.roboflow.com/$persistedDetectorModelId')
        .replace(queryParameters: {
      'api_key': apiKey,
      'confidence': '$detectorRequestConfidencePercent',
      'format': 'json',
    });

/// class_id -> label pairs of aedifica/12 that correspond to catalog parts
/// (the label is the part number). Mirrors the supported rows of
/// public.detector_classes, for the quick scan only: it never touches the
/// database. Outputs 2–14 are residual and are not listed.
const Map<int, String> quickScanSupportedClasses = {
  0: '3003',
  1: '3001',
  15: '3040',
};

/// Parses a Roboflow response from [persistedDetectorModelId] into individual
/// normalized predictions. `resolved_model.model_id` is read from the
/// response body as Roboflow returned it (the app never adds or rewrites it)
/// and must equal [servedDetectorModelId]; the result then carries the
/// canonical [persistedDetectorModelId].
///
/// Values are validated, never repaired: a single malformed prediction makes
/// the whole response unsavable (no box is skipped silently). An empty
/// prediction list is valid.
DetectorResult parseDetectorResponse(Object? json) {
  if (json is! Map) {
    throw const DetectorResponseException(
        'La respuesta del detector no tiene el formato esperado.');
  }

  final resolvedModel = json['resolved_model'];
  final modelId = resolvedModel is Map ? resolvedModel['model_id'] : null;
  if (modelId is! String) {
    throw const DetectorResponseException(
        'La respuesta no indica qué modelo la generó.');
  }
  if (modelId != servedDetectorModelId) {
    throw DetectorResponseException(
        'La respuesta proviene del modelo $modelId; solo se pueden guardar '
        'resultados de $persistedDetectorModelId.');
  }

  final image = json['image'];
  if (image is! Map) {
    throw const DetectorResponseException(
        'La respuesta no incluye las dimensiones de la imagen.');
  }
  final width = _positiveInt(image['width']);
  final height = _positiveInt(image['height']);
  if (width == null || height == null) {
    throw const DetectorResponseException(
        'Las dimensiones de la imagen en la respuesta no son válidas.');
  }

  final rawPredictions = json['predictions'];
  if (rawPredictions is! List) {
    throw const DetectorResponseException(
        'La respuesta no incluye la lista de predicciones.');
  }

  final predictions = <DetectorPrediction>[];
  for (var i = 0; i < rawPredictions.length; i++) {
    predictions.add(_parsePrediction(rawPredictions[i], i + 1, width, height));
  }

  return DetectorResult(
    // The served alias was checked above; internally the result belongs to
    // the canonical id that the registry and scan contracts use.
    modelId: persistedDetectorModelId,
    imageWidth: width,
    imageHeight: height,
    predictions: List.unmodifiable(predictions),
  );
}

DetectorPrediction _parsePrediction(
  Object? raw,
  int position,
  int imageWidth,
  int imageHeight,
) {
  Never fail(String problem) => throw DetectorResponseException(
      'La predicción $position $problem No se puede guardar este resultado.');

  if (raw is! Map) fail('no tiene el formato esperado.');

  final classId = raw['class_id'];
  if (classId is! num) fail('no incluye class_id.');
  if (!classId.isFinite ||
      classId != classId.truncate() ||
      classId < 0 ||
      classId > 2147483647) {
    fail('tiene un class_id no válido.');
  }

  final rawClass = raw['class'];
  if (rawClass is! String || rawClass.trim().isEmpty) {
    fail('no incluye la clase detectada.');
  }

  final confidence = _finite(raw['confidence']);
  if (confidence == null || confidence < 0 || confidence > 1) {
    fail('tiene una confianza no válida.');
  }

  final x = _finite(raw['x']);
  final y = _finite(raw['y']);
  final w = _finite(raw['width']);
  final h = _finite(raw['height']);
  if (x == null || y == null || w == null || h == null) {
    fail('no incluye una caja completa.');
  }
  // Centre inside the image, size positive and no larger than the image.
  if (x < 0 ||
      x > imageWidth ||
      y < 0 ||
      y > imageHeight ||
      w <= 0 ||
      w > imageWidth ||
      h <= 0 ||
      h > imageHeight) {
    fail('tiene una caja fuera de la imagen.');
  }

  return DetectorPrediction(
    classId: classId.toInt(),
    rawClass: rawClass,
    confidence: confidence,
    bboxX: x / imageWidth,
    bboxY: y / imageHeight,
    bboxWidth: w / imageWidth,
    bboxHeight: h / imageHeight,
  );
}

double? _finite(Object? value) {
  if (value is! num || !value.isFinite) return null;
  return value.toDouble();
}

int? _positiveInt(Object? value) {
  if (value is! num || !value.isFinite || value <= 0) return null;
  if (value != value.truncate()) return null;
  return value.toInt();
}
