import 'dart:math' as math;
import 'dart:ui';

import 'vision_event.dart';

/// Maps upright crop coordinates to the local logical size of the AndroidView.
class VisionCoordinateMapper {
  VisionCoordinateMapper._(
      this._matrix, this._scaleX, this._scaleY, this.visible);

  final List<double> _matrix;
  final double _scaleX, _scaleY;
  final Rect visible;

  static VisionCoordinateMapper? create(
      VisionGeometryEvent geometry, Size logicalSize, double devicePixelRatio) {
    final native = geometry.previewSizePx;
    if (logicalSize.isEmpty ||
        !logicalSize.isFinite ||
        !devicePixelRatio.isFinite ||
        devicePixelRatio <= 0 ||
        (logicalSize.width * devicePixelRatio - native.width).abs() > 2 ||
        (logicalSize.height * devicePixelRatio - native.height).abs() > 2) {
      return null;
    }
    final m = geometry.toPreviewPx;
    if (m.length != 9 || m.any((value) => !value.isFinite)) return null;
    // Check for a singular transform without being sensitive to pixel scale.
    final normalized = <double>[];
    for (var i = 0; i < 9; i += 3) {
      final scale =
          math.max(m[i].abs(), math.max(m[i + 1].abs(), m[i + 2].abs()));
      if (scale == 0) return null;
      normalized.addAll([m[i] / scale, m[i + 1] / scale, m[i + 2] / scale]);
    }
    final n = normalized;
    final determinant = n[0] * (n[4] * n[8] - n[5] * n[7]) -
        n[1] * (n[3] * n[8] - n[5] * n[6]) +
        n[2] * (n[3] * n[7] - n[4] * n[6]);
    if (determinant.abs() < 1e-9) return null;

    final sx = logicalSize.width / native.width;
    final sy = logicalSize.height / native.height;
    final rect = geometry.contentRectPx;
    final visible = Rect.fromLTRB(
            rect.left * sx, rect.top * sy, rect.right * sx, rect.bottom * sy)
        .intersect(Offset.zero & logicalSize);
    if (visible.isEmpty || !visible.isFinite) return null;
    return VisionCoordinateMapper._(m, sx, sy, visible);
  }

  double _w(double u, double v) => _matrix[6] * u + _matrix[7] * v + _matrix[8];

  Offset? point(double u, double v) {
    final w = _w(u, v);
    if (!w.isFinite || w.abs() < 1e-9) return null;
    final m = _matrix;
    final x = (m[0] * u + m[1] * v + m[2]) / w * _scaleX;
    final y = (m[3] * u + m[4] * v + m[5]) / w * _scaleY;
    return x.isFinite && y.isFinite ? Offset(x, y) : null;
  }

  Rect? box(VisionRect<double> box) {
    if (box.left >= box.right || box.top >= box.bottom) return null;
    final corners = [
      (box.left, box.top),
      (box.right, box.top),
      (box.left, box.bottom),
      (box.right, box.bottom),
    ];
    final positive = _w(box.left, box.top) > 0;
    Rect? bounds;
    for (final (u, v) in corners) {
      final offset = point(u, v);
      if (offset == null || (_w(u, v) > 0) != positive) return null;
      final corner = Rect.fromPoints(offset, offset);
      bounds = bounds?.expandToInclude(corner) ?? corner;
    }
    final clipped = bounds!.intersect(visible);
    return clipped.isEmpty ? null : clipped;
  }
}
