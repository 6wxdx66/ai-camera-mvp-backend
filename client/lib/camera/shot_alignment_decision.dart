import 'dart:math' as math;
import 'dart:ui';

import 'shot_alignment_coordinates.dart';

export 'shot_alignment_coordinates.dart' show ShotAlignmentState;

final class ShotAlignmentThresholds {
  ShotAlignmentThresholds({required this.enterRatio, required this.exitRatio}) {
    if (!enterRatio.isFinite ||
        !exitRatio.isFinite ||
        enterRatio <= 0 ||
        enterRatio >= exitRatio) {
      throw ArgumentError('Expected finite ratios with 0 < enterRatio < '
          'exitRatio, got [$enterRatio, $exitRatio].');
    }
  }

  final double enterRatio, exitRatio;
}

typedef ShotAlignmentDecision = ({
  ShotAlignmentState state,
  double? pixelDistance,
  double? normalizedDistance,
});

/// Keep the previous result for the same target, geometry and guidance session.
/// On a scope change pass [resetHistory], even if the previous result was
/// aligned. Feed back hidden on evidence loss to clear the hysteresis.
ShotAlignmentDecision decideShotAlignment({
  required Offset? subject,
  required Offset? target,
  required Rect? visiblePreview,
  required bool evidenceValid,
  required ShotAlignmentState previousState,
  required ShotAlignmentThresholds thresholds,
  bool resetHistory = false,
}) {
  const hidden = (
    state: ShotAlignmentState.hidden,
    pixelDistance: null,
    normalizedDistance: null,
  );
  if (!evidenceValid ||
      subject == null ||
      target == null ||
      visiblePreview == null ||
      !isAlignmentPoint(subject) ||
      !isAlignmentPoint(target) ||
      !isAlignmentPreview(visiblePreview)) {
    return hidden;
  }

  // Scale the difference first so a large preview origin cannot affect it.
  final delta = scaleAlignmentVector(subject - target, visiblePreview);
  final major = math.max(delta.dx.abs(), delta.dy.abs());
  final minor = math.min(delta.dx.abs(), delta.dy.abs());
  // Equivalent to sqrt(dx² + dy²), without squaring large pixel values.
  final fraction = major == 0 ? 0.0 : minor / major;
  final pixels = major * math.sqrt(1 + fraction * fraction);
  final ratio = pixels / visiblePreview.shortestSide;
  if (!pixels.isFinite || !ratio.isFinite) return hidden;

  final threshold = !resetHistory && previousState == ShotAlignmentState.aligned
      ? thresholds.exitRatio
      : thresholds.enterRatio;
  // A few floating-point steps at the threshold, not a second hysteresis band.
  final rounding = threshold * (8 * 2.220446049250313e-16);
  return (
    state: ratio - threshold <= rounding
        ? ShotAlignmentState.aligned
        : ShotAlignmentState.aligning,
    pixelDistance: pixels,
    normalizedDistance: ratio,
  );
}
