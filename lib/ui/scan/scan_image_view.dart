import 'dart:async';

import 'package:camera_test_app/data/scan_repository.dart';
import 'package:flutter/material.dart';

/// Reads the decoded size of [provider] (after the platform decoder applied
/// any EXIF orientation), or null if it cannot be decoded.
typedef ImageSizeResolver = Future<Size?> Function(ImageProvider provider);

Future<Size?> resolveDecodedImageSize(ImageProvider provider) {
  final completer = Completer<Size?>();
  final stream = provider.resolve(ImageConfiguration.empty);
  late final ImageStreamListener listener;
  listener = ImageStreamListener(
    (info, _) {
      if (!completer.isCompleted) {
        completer.complete(Size(
          info.image.width.toDouble(),
          info.image.height.toDouble(),
        ));
      }
      stream.removeListener(listener);
    },
    onError: (error, stackTrace) {
      if (!completer.isCompleted) completer.complete(null);
      stream.removeListener(listener);
    },
  );
  stream.addListener(listener);
  return completer.future;
}

/// Where a normalized centre box lands inside [imageRect].
Rect detectionRect(ScanDetection detection, Rect imageRect) {
  final width = detection.bboxWidth * imageRect.width;
  final height = detection.bboxHeight * imageRect.height;
  return Rect.fromLTWH(
    imageRect.left + detection.bboxX * imageRect.width - width / 2,
    imageRect.top + detection.bboxY * imageRect.height - height / 2,
    width,
    height,
  );
}

/// The rectangle a [BoxFit.contain] image of [imageSize] occupies inside
/// [container] (centred, margins excluded).
Rect containedImageRect(Size imageSize, Size container) {
  final fitted = applyBoxFit(BoxFit.contain, imageSize, container);
  return Alignment.center.inscribe(
    fitted.destination,
    Offset.zero & container,
  );
}

/// The local photo with one numbered box per detection. Boxes are drawn only
/// when the decoded photo has exactly the dimensions the detector reported;
/// otherwise the photo is shown alone with an explanation, rather than with
/// misplaced boxes.
class ScanImageView extends StatefulWidget {
  const ScanImageView({
    super.key,
    required this.image,
    required this.analyzedWidth,
    required this.analyzedHeight,
    required this.detections,
    this.sizeResolver = resolveDecodedImageSize,
    this.maxHeight = 360,
  });

  final ImageProvider image;
  final int analyzedWidth;
  final int analyzedHeight;
  final List<ScanDetection> detections;
  final ImageSizeResolver sizeResolver;
  final double maxHeight;

  @override
  State<ScanImageView> createState() => _ScanImageViewState();
}

class _ScanImageViewState extends State<ScanImageView> {
  Size? _decodedSize;
  bool _resolved = false;

  @override
  void initState() {
    super.initState();
    _resolve();
  }

  @override
  void didUpdateWidget(ScanImageView oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.image != widget.image) {
      _resolved = false;
      _decodedSize = null;
      _resolve();
    }
  }

  Future<void> _resolve() async {
    final image = widget.image;
    final size = await widget.sizeResolver(image);
    if (!mounted || image != widget.image) return;
    setState(() {
      _decodedSize = size;
      _resolved = true;
    });
  }

  bool get _aligned {
    final size = _decodedSize;
    return size != null &&
        size.width == widget.analyzedWidth &&
        size.height == widget.analyzedHeight;
  }

  @override
  Widget build(BuildContext context) {
    final analyzed = Size(
      widget.analyzedWidth.toDouble(),
      widget.analyzedHeight.toDouble(),
    );
    final aligned = _aligned;

    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        ConstrainedBox(
          constraints: BoxConstraints(maxHeight: widget.maxHeight),
          child: LayoutBuilder(
            builder: (context, constraints) {
              final container = Size(
                constraints.maxWidth,
                constraints.maxHeight.isFinite
                    ? constraints.maxHeight
                    : widget.maxHeight,
              );
              final imageRect = containedImageRect(analyzed, container);
              return SizedBox(
                width: container.width,
                height: container.height,
                child: Stack(
                  children: [
                    Positioned.fill(
                      child: Image(
                        image: widget.image,
                        fit: BoxFit.contain,
                        errorBuilder: (context, error, stackTrace) =>
                            const Center(child: Icon(Icons.broken_image)),
                      ),
                    ),
                    if (aligned)
                      for (var i = 0; i < widget.detections.length; i++)
                        Positioned.fromRect(
                          rect: detectionRect(widget.detections[i], imageRect),
                          child: _DetectionBox(
                            key: ValueKey('scan-box-${i + 1}'),
                            number: i + 1,
                            detection: widget.detections[i],
                          ),
                        ),
                  ],
                ),
              );
            },
          ),
        ),
        if (_resolved && !aligned)
          Padding(
            padding: const EdgeInsets.only(top: 8),
            child: Text(
              _decodedSize == null
                  ? 'No se pudo leer la foto; las cajas no se muestran.'
                  : 'La foto (${_decodedSize!.width.toInt()} × '
                      '${_decodedSize!.height.toInt()}) no coincide con la '
                      'imagen analizada (${widget.analyzedWidth} × '
                      '${widget.analyzedHeight}); las cajas no se muestran '
                      'para no ubicarlas mal.',
              style: Theme.of(context).textTheme.bodySmall,
            ),
          ),
      ],
    );
  }
}

class _DetectionBox extends StatelessWidget {
  const _DetectionBox({
    super.key,
    required this.number,
    required this.detection,
  });

  final int number;
  final ScanDetection detection;

  @override
  Widget build(BuildContext context) {
    final color = reviewStatusColor(context, detection.reviewStatus);
    final label = detectionBoxLabel(number, detection);
    return DecoratedBox(
      decoration: BoxDecoration(border: Border.all(color: color, width: 2)),
      // The label never paints past the box: it is cut (with an ellipsis
      // when there is room for one) and the full text stays available on
      // long-press / hover.
      child: ClipRect(
        child: Align(
          alignment: Alignment.topLeft,
          child: Tooltip(
            message: label,
            child: Container(
              color: color,
              padding: const EdgeInsets.symmetric(horizontal: 3),
              child: Text(
                label,
                maxLines: 1,
                softWrap: false,
                overflow: TextOverflow.ellipsis,
                style: const TextStyle(color: Colors.white, fontSize: 11),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

/// "1 - Brick 2 x 2": the list number plus the part this box stands for —
/// the resolved part once accepted/corrected, otherwise the predicted one
/// (a rejected box keeps its prediction and its rejected colour). Falls back
/// to the part number when the catalog name is missing, and to
/// "No reconocida" without a part. Never derived from raw_class.
String detectionBoxLabel(int number, ScanDetection detection) {
  final String? partNumber;
  final String? name;
  switch (detection.reviewStatus) {
    case DetectionReviewStatus.accepted:
    case DetectionReviewStatus.corrected:
      partNumber = detection.resolvedPartNumber;
      name = detection.resolvedPartName;
    case DetectionReviewStatus.pending:
    case DetectionReviewStatus.rejected:
      partNumber = detection.predictedPartNumber;
      name = detection.predictedPartName;
  }
  if (partNumber == null) return '$number - No reconocida';
  final trimmed = name?.trim();
  return '$number - ${trimmed == null || trimmed.isEmpty ? partNumber : trimmed}';
}

Color reviewStatusColor(BuildContext context, DetectionReviewStatus status) {
  switch (status) {
    case DetectionReviewStatus.pending:
      return Colors.orange.shade700;
    case DetectionReviewStatus.accepted:
      return Colors.green.shade700;
    case DetectionReviewStatus.corrected:
      return Colors.blue.shade700;
    case DetectionReviewStatus.rejected:
      return Colors.grey.shade600;
  }
}
