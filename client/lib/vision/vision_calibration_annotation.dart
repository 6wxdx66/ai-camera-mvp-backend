import 'package:material_ui/material_ui.dart';

/// Converts between the annotation viewport and original image pixels.
class CalibrationImageMapping {
  CalibrationImageMapping(Size viewport, this.imageSize, this.transform)
      : fittedRect = Alignment.center.inscribe(
            applyBoxFit(BoxFit.contain, imageSize, viewport).destination,
            Offset.zero & viewport);

  final Rect fittedRect;
  final Size imageSize;
  final Matrix4 transform;

  double get zoom => transform.getMaxScaleOnAxis();
  Rect get renderedRect => MatrixUtils.transformRect(transform, fittedRect);

  CalibrationMark? markAt(Offset viewportPoint) {
    if (fittedRect.isEmpty) return null;
    final inverse = Matrix4.copy(transform);
    final determinant = inverse.invert();
    if (!determinant.isFinite || determinant == 0) return null;
    final scene = MatrixUtils.transformPoint(inverse, viewportPoint);
    if (!fittedRect.contains(scene)) return null;
    final local = scene - fittedRect.topLeft;
    return CalibrationMark(
      Offset(local.dx * imageSize.width / fittedRect.width,
          local.dy * imageSize.height / fittedRect.height),
      zoom,
      renderedRect,
    );
  }

  Offset positionOf(Offset pixels) => MatrixUtils.transformPoint(
        transform,
        fittedRect.topLeft +
            Offset(pixels.dx * fittedRect.width / imageSize.width,
                pixels.dy * fittedRect.height / imageSize.height),
      );
}

class CalibrationMark {
  const CalibrationMark(this.pixels, this.zoom, this.renderedRect,
      {this.nudged = false});

  final Offset pixels;
  final double zoom;
  final Rect renderedRect;
  final bool nudged;

  Offset normalized(Size size) =>
      Offset(pixels.dx / size.width, pixels.dy / size.height);

  CalibrationMark nudge(Offset delta, Size size) => CalibrationMark(
        Offset((pixels.dx + delta.dx).clamp(0.0, size.width - .000001),
            (pixels.dy + delta.dy).clamp(0.0, size.height - .000001)),
        zoom,
        renderedRect,
        nudged: true,
      );

  Map<String, Object?> toJson() => {
        'pixel': [pixels.dx, pixels.dy],
        'zoomAtTap': zoom,
        'renderedRectAtTap': calibrationRectValues(renderedRect),
        'usedPixelNudge': nudged,
      };
}

List<double> calibrationRectValues(Rect rect) =>
    [rect.left, rect.top, rect.right, rect.bottom];
