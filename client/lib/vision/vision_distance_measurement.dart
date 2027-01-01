import 'dart:math' as math;
import 'dart:ui';

typedef DistanceProxy = ({
  double? upperY,
  double? lowerY,
  double? ratio,
  String? reason,
});

/// A/B/C height proxies from one set of screened RAW preview-local points.
/// These numbers carry no claim of full-body coverage or permission to guide.
class VisionDistanceMeasurement {
  VisionDistanceMeasurement._({
    required this.visible,
    required this.pointCount,
    required this.faceCount,
    required this.highestFaceY,
    required this.medianFaceY,
    required this.leftAnkleY,
    required this.rightAnkleY,
    required this.a,
    required this.b,
    required this.c,
  });

  factory VisionDistanceMeasurement.unavailable(String reason) {
    final missing = _missing(reason);
    return VisionDistanceMeasurement._(
        visible: null,
        pointCount: 0,
        faceCount: 0,
        highestFaceY: null,
        medianFaceY: null,
        leftAnkleY: null,
        rightAnkleY: null,
        a: missing,
        b: missing,
        c: missing);
  }

  factory VisionDistanceMeasurement.fromProjection(
      Rect visible, Map<String, double> projectedY) {
    if (!visible.isFinite ||
        visible.isEmpty ||
        !visible.width.isFinite ||
        !visible.height.isFinite) {
      return VisionDistanceMeasurement.unavailable('invalidVisibleRegion');
    }

    double? top, bottom, leftAnkle, rightAnkle;
    final face = <double>[];
    var count = 0;
    for (final entry in projectedY.entries) {
      final y = entry.value;
      if (!y.isFinite || y < visible.top || y >= visible.bottom) continue;
      count++;
      top = top == null ? y : math.min(top, y);
      bottom = bottom == null ? y : math.max(bottom, y);
      switch (entry.key) {
        case 'nose' || 'leftEye' || 'rightEye' || 'leftEar' || 'rightEar':
          face.add(y);
        case 'leftAnkle':
          leftAnkle = y;
        case 'rightAnkle':
          rightAnkle = y;
      }
    }
    face.sort();
    final highestFace = face.firstOrNull;
    final medianFace = face.isEmpty
        ? null
        : _mean(face[(face.length - 1) ~/ 2], face[face.length ~/ 2]);
    final faceAnkleError =
        face.isEmpty && (leftAnkle == null || rightAnkle == null)
            ? 'missingFaceAndAnkles'
            : face.isEmpty
                ? 'missingFace'
                : leftAnkle == null || rightAnkle == null
                    ? 'missingAnkles'
                    : null;
    return VisionDistanceMeasurement._(
      visible: visible,
      pointCount: count,
      faceCount: face.length,
      highestFaceY: highestFace,
      medianFaceY: medianFace,
      leftAnkleY: leftAnkle,
      rightAnkleY: rightAnkle,
      a: count < 2
          ? _missing('insufficientPoints')
          : _span(top!, bottom!, visible.height),
      b: faceAnkleError != null
          ? _missing(faceAnkleError)
          : _span(
              highestFace!, math.max(leftAnkle!, rightAnkle!), visible.height),
      c: faceAnkleError != null
          ? _missing(faceAnkleError)
          : _span(medianFace!, _mean(leftAnkle!, rightAnkle!), visible.height),
    );
  }

  final Rect? visible;
  final int pointCount, faceCount;
  final double? highestFaceY, medianFaceY, leftAnkleY, rightAnkleY;
  final DistanceProxy a, b, c;

  bool get hasMeasurement =>
      a.ratio != null || b.ratio != null || c.ratio != null;

  static double _mean(double a, double b) => a / 2 + b / 2;

  static DistanceProxy _missing(String reason) =>
      (upperY: null, lowerY: null, ratio: null, reason: reason);

  static DistanceProxy _span(double upper, double lower, double height) {
    if (lower <= upper) return _missing('nonPositiveSpan');
    final ratio = (lower - upper) / height;
    if (!ratio.isFinite || ratio <= 0 || ratio > 1) {
      return _missing('invalidRatio');
    }
    return (upperY: upper, lowerY: lower, ratio: ratio, reason: null);
  }

  Map<String, Object?> toJson() => {
        if (visible case final rect?)
          'visiblePx': {
            'left': rect.left,
            'top': rect.top,
            'width': rect.width,
            'height': rect.height,
          },
        'pointCount': pointCount,
        'faceCount': faceCount,
        'highestFaceY': highestFaceY,
        'medianFaceY': medianFaceY,
        'leftAnkleValid': leftAnkleY != null,
        'rightAnkleValid': rightAnkleY != null,
        'leftAnkleY': leftAnkleY,
        'rightAnkleY': rightAnkleY,
        'a': _encode(a),
        'b': _encode(b),
        'c': _encode(c),
      };

  static Map<String, Object?> _encode(DistanceProxy span) => {
        'ratio': span.ratio,
        if (span.reason case final reason?) 'reason': reason,
        if (span.ratio != null) ...{
          'upperY': span.upperY,
          'lowerY': span.lowerY,
        },
      };
}
