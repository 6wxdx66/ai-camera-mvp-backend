import 'shot_action_result.dart';

enum ShotDistanceEvidence { unavailable, insufficient, available }

/// Caller-supplied closed target interval for the distance step.
final class ShotDistanceTarget {
  ShotDistanceTarget({
    required this.minimumRatio,
    required this.maximumRatio,
  }) {
    if (!minimumRatio.isFinite ||
        !maximumRatio.isFinite ||
        minimumRatio <= 0 ||
        minimumRatio >= maximumRatio ||
        maximumRatio > 1) {
      throw ArgumentError('Expected finite ratios with 0 < minimumRatio '
          '< maximumRatio <= 1, got [$minimumRatio, $maximumRatio].');
    }
  }

  final double minimumRatio;
  final double maximumRatio;
}

/// Uses an upstream measurement relative to the effective viewfinder height.
/// The upstream caller defines and validates which body evidence it measures.
ShotActionResult decideShotDistance({
  required ShotDistanceEvidence evidence,
  required ShotDistanceTarget target,
  double? heightRatio,
}) {
  if (evidence == ShotDistanceEvidence.unavailable) {
    return ShotActionResult.unavailable;
  }
  if (evidence == ShotDistanceEvidence.insufficient ||
      heightRatio == null ||
      !heightRatio.isFinite ||
      heightRatio <= 0 ||
      heightRatio > 1) {
    return ShotActionResult.insufficientEvidence;
  }
  if (heightRatio < target.minimumRatio) return ShotActionResult.moveCloser;
  if (heightRatio > target.maximumRatio) return ShotActionResult.moveFarther;
  return ShotActionResult.distanceSatisfied;
}
