import 'dart:async';
import 'dart:math' as math;

import 'package:camera_test_app/data/scan_repository.dart';
import 'package:camera_test_app/ui/theme/graphite_theme.dart';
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
    this.onTap,
    this.onDetectionTap,
  });

  final ImageProvider image;
  final int analyzedWidth;
  final int analyzedHeight;
  final List<ScanDetection> detections;
  final ImageSizeResolver sizeResolver;
  final double maxHeight;

  /// A tap on the photo (the review opens it full screen). When set and
  /// [onDetectionTap] is not, the whole photo is the target and a hint is
  /// shown under it.
  final VoidCallback? onTap;

  /// A tap on a box or its label, with the detection's index. Taps that
  /// hit no detection go to [onTap], if any.
  final ValueChanged<int>? onDetectionTap;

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

    final photo = ConstrainedBox(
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
          final boxes = [
            for (final detection in widget.detections)
              detectionRect(detection, imageRect),
          ];
          final labels = [
            for (var i = 0; i < widget.detections.length; i++)
              detectionBoxLabel(i + 1, widget.detections[i]),
          ];
          final textScaler = MediaQuery.textScalerOf(context)
              .clamp(maxScaleFactor: _labelMaxTextScale);
          // Measured and painted with the same resolved style.
          final labelStyle =
              DefaultTextStyle.of(context).style.merge(_labelStyle);
          final labelSizes = [
            for (final label in labels)
              _measureLabel(label, labelStyle, textScaler),
          ];
          final labelOrigins = aligned
              ? layoutDetectionLabels(
                  boxes: boxes,
                  labelSizes: labelSizes,
                  bounds: imageRect,
                )
              : const <Offset>[];
          final onDetectionTap = widget.onDetectionTap;
          final overlay = SizedBox(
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
                if (aligned) ...[
                  for (var i = 0; i < widget.detections.length; i++)
                    Positioned.fromRect(
                      rect: boxes[i],
                      child: _DetectionBox(
                        key: ValueKey('scan-box-${i + 1}'),
                        color: reviewStatusColor(
                            context, widget.detections[i].reviewStatus),
                      ),
                    ),
                  // Labels are sized by their text, not by the box, and
                  // painted after every box so no border crosses them.
                  for (var i = 0; i < widget.detections.length; i++)
                    Positioned(
                      left: labelOrigins[i].dx,
                      top: labelOrigins[i].dy,
                      child: _DetectionLabel(
                        key: ValueKey('scan-label-${i + 1}'),
                        label: labels[i],
                        color: reviewStatusColor(
                            context, widget.detections[i].reviewStatus),
                        style: labelStyle,
                        textScaler: textScaler,
                      ),
                    ),
                ],
              ],
            ),
          );
          if (!aligned || onDetectionTap == null) return overlay;
          return GestureDetector(
            behavior: HitTestBehavior.opaque,
            onTapUp: (details) {
              final index = detectionIndexAt(
                details.localPosition,
                boxes: boxes,
                labels: [
                  for (var i = 0; i < boxes.length; i++)
                    labelOrigins[i] & labelSizes[i],
                ],
              );
              if (index != null) {
                onDetectionTap(index);
              } else {
                widget.onTap?.call();
              }
            },
            child: overlay,
          );
        },
      ),
    );

    return Column(
      mainAxisSize: MainAxisSize.min,
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        if (widget.onTap != null && widget.onDetectionTap == null) ...[
          GestureDetector(
            key: const ValueKey('scan-photo'),
            onTap: widget.onTap,
            child: photo,
          ),
          Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Row(
              children: [
                Icon(Icons.zoom_in,
                    size: 16, color: GraphiteColors.of(context).textSecondary),
                const SizedBox(width: 4),
                Expanded(
                  child: Text(
                    'Toca la foto para ampliarla.',
                    style: Theme.of(context).textTheme.bodySmall?.copyWith(
                        color: GraphiteColors.of(context).textSecondary),
                  ),
                ),
              ],
            ),
          ),
        ] else
          photo,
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

// Small and see-through so the pieces stay visible; the full-screen view
// zooms labels together with the photo.
const double _labelFontSize = 6;
const double _labelOpacity = 0.65;
const double _labelMaxTextScale = 1.3;
const EdgeInsets _labelPadding =
    EdgeInsets.symmetric(horizontal: 2, vertical: 0.5);
const TextStyle _labelStyle = TextStyle(
  color: Colors.white,
  fontSize: _labelFontSize,
  fontWeight: FontWeight.w600,
  height: 1.2,
);

/// The size a label's background takes: its text plus padding, nothing more.
Size _measureLabel(String label, TextStyle style, TextScaler textScaler) {
  final painter = TextPainter(
    text: TextSpan(text: label, style: style),
    textDirection: TextDirection.ltr,
    textScaler: textScaler,
    maxLines: 1,
  )..layout();
  final size = Size(
    painter.width + _labelPadding.horizontal,
    painter.height + _labelPadding.vertical,
  );
  painter.dispose();
  return size;
}

/// Which detection a tap at [point] means, or null. Labels win, topmost
/// (last painted) first; otherwise the smallest box containing the point,
/// so a small piece inside a larger box stays reachable. An exact hit is
/// looked for first; only then are hit areas padded by [slop], so tiny
/// labels and boxes can still be tapped without stealing from neighbours.
int? detectionIndexAt(
  Offset point, {
  required List<Rect> boxes,
  required List<Rect> labels,
  double slop = 4,
}) {
  int? hit(double pad) {
    for (var i = labels.length - 1; i >= 0; i--) {
      if (labels[i].inflate(pad).contains(point)) return i;
    }
    int? best;
    double? bestArea;
    for (var i = 0; i < boxes.length; i++) {
      if (!boxes[i].inflate(pad).contains(point)) continue;
      final area = boxes[i].width * boxes[i].height;
      if (bestArea == null || area < bestArea) {
        best = i;
        bestArea = area;
      }
    }
    return best;
  }

  return hit(0) ?? hit(slop);
}

/// Top-left corner of each label (same order as [boxes]).
///
/// A label goes just above its box, aligned with its left edge; when there
/// is no room above (box near the top of the image) it goes just below.
/// Every label stays inside [bounds]. If that spot overlaps a label already
/// placed, the nearest free spot directly above or below one of those labels
/// is used instead; with none free, the preferred spot is kept.
List<Offset> layoutDetectionLabels({
  required List<Rect> boxes,
  required List<Size> labelSizes,
  required Rect bounds,
}) {
  final placed = <Rect>[];
  final origins = <Offset>[];
  for (var i = 0; i < boxes.length; i++) {
    final box = boxes[i];
    final size = labelSizes[i];
    final maxLeft = math.max(bounds.left, bounds.right - size.width);
    final maxTop = math.max(bounds.top, bounds.bottom - size.height);
    final left = box.left.clamp(bounds.left, maxLeft);
    bool fits(double top) => top >= bounds.top - 0.01 && top <= maxTop + 0.01;

    final above = box.top - size.height;
    final below = box.bottom;
    final preferred = fits(above)
        ? above
        : fits(below)
            ? below
            : box.top.clamp(bounds.top, maxTop);

    bool free(double top) {
      final rect = Rect.fromLTWH(left, top, size.width, size.height);
      return placed.every((other) => !other.overlaps(rect));
    }

    final candidates = <double>[
      preferred,
      if (fits(below)) below,
      for (final other in placed) ...[
        other.top - size.height,
        other.bottom,
      ],
    ].where((top) => fits(top) && free(top)).toList()
      ..sort((a, b) => (a - preferred).abs().compareTo((b - preferred).abs()));

    final top = candidates.isEmpty ? preferred : candidates.first;
    origins.add(Offset(left, top));
    placed.add(Rect.fromLTWH(left, top, size.width, size.height));
  }
  return origins;
}

class _DetectionBox extends StatelessWidget {
  const _DetectionBox({super.key, required this.color});

  final Color color;

  @override
  Widget build(BuildContext context) {
    return DecoratedBox(
      decoration: BoxDecoration(border: Border.all(color: color, width: 1.5)),
    );
  }
}

class _DetectionLabel extends StatelessWidget {
  const _DetectionLabel({
    super.key,
    required this.label,
    required this.color,
    required this.style,
    required this.textScaler,
  });

  final String label;
  final Color color;
  final TextStyle style;
  final TextScaler textScaler;

  @override
  Widget build(BuildContext context) {
    return Tooltip(
      message: label,
      child: Container(
        color: color.withValues(alpha: _labelOpacity),
        padding: _labelPadding,
        child: Text(
          label,
          maxLines: 1,
          softWrap: false,
          textScaler: textScaler,
          style: style,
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
