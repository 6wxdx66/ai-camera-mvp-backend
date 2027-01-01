import 'package:flutter_test/flutter_test.dart';
import 'package:photo_app/camera/shot_action_result.dart';
import 'package:photo_app/camera/shot_distance_decision.dart';

void main() {
  // Synthetic test interval only. It does not describe product thresholds.
  final target = ShotDistanceTarget(minimumRatio: 0.50, maximumRatio: 0.75);

  ShotActionResult decide(double? ratio,
          {ShotDistanceEvidence evidence = ShotDistanceEvidence.available,
          ShotDistanceTarget? interval}) =>
      decideShotDistance(
        evidence: evidence,
        target: interval ?? target,
        heightRatio: ratio,
      );

  test('valid measurements compare against a closed target interval', () {
    for (final (ratio, expected) in [
      (0.35, ShotActionResult.moveCloser),
      (0.4999, ShotActionResult.moveCloser),
      (0.50, ShotActionResult.distanceSatisfied),
      (0.5001, ShotActionResult.distanceSatisfied),
      (0.60, ShotActionResult.distanceSatisfied),
      (0.7499, ShotActionResult.distanceSatisfied),
      (0.75, ShotActionResult.distanceSatisfied),
      (0.7501, ShotActionResult.moveFarther),
      (0.85, ShotActionResult.moveFarther),
      (1.0, ShotActionResult.moveFarther),
    ]) {
      expect(decide(ratio), expected, reason: 'ratio $ratio');
    }
  });

  test('a missing or invalid measurement yields insufficient evidence', () {
    for (final ratio in [
      null,
      0.0,
      -0.01,
      1.01,
      double.nan,
      double.infinity,
      double.negativeInfinity,
    ]) {
      expect(decide(ratio), ShotActionResult.insufficientEvidence,
          reason: 'ratio $ratio');
    }
    expect(
      decideShotDistance(
          evidence: ShotDistanceEvidence.available, target: target),
      ShotActionResult.insufficientEvidence,
    );
  });

  test('unavailable takes precedence over measurement presence or validity',
      () {
    for (final ratio in [0.35, 0.85, null, double.nan]) {
      expect(decide(ratio, evidence: ShotDistanceEvidence.unavailable),
          ShotActionResult.unavailable);
    }
  });

  test('a numerical ratio cannot substitute for reliable evidence', () {
    for (final ratio in [0.35, 0.60, 0.85]) {
      expect(decide(ratio, evidence: ShotDistanceEvidence.insufficient),
          ShotActionResult.insufficientEvidence);
    }
  });

  test('invalid intervals fail at construction', () {
    for (final (minimum, maximum) in [
      (0.75, 0.50),
      (0.50, 0.50),
      (0.0, 0.75),
      (-0.01, 0.75),
      (0.50, 1.01),
      (double.nan, 0.75),
      (0.50, double.nan),
      (double.infinity, 0.75),
      (0.50, double.infinity),
      (double.negativeInfinity, 0.75),
      (0.50, double.negativeInfinity),
    ]) {
      expect(
        () => ShotDistanceTarget(minimumRatio: minimum, maximumRatio: maximum),
        throwsArgumentError,
        reason: 'interval [$minimum, $maximum]',
      );
    }
  });

  test('the same measurement can produce different decisions by target', () {
    expect(
        decide(0.60,
            interval:
                ShotDistanceTarget(minimumRatio: 0.65, maximumRatio: 1.0)),
        ShotActionResult.moveCloser);
    expect(decide(0.60), ShotActionResult.distanceSatisfied);
    expect(
        decide(0.60,
            interval:
                ShotDistanceTarget(minimumRatio: 0.30, maximumRatio: 0.55)),
        ShotActionResult.moveFarther);
    expect(
        decide(1.0,
            interval:
                ShotDistanceTarget(minimumRatio: 0.65, maximumRatio: 1.0)),
        ShotActionResult.distanceSatisfied);
  });

  test('repeat calls give the same result after unrelated decisions', () {
    expect(decide(0.35), ShotActionResult.moveCloser);
    expect(decide(0.85), ShotActionResult.moveFarther);
    expect(decide(0.60), ShotActionResult.distanceSatisfied);
    expect(decide(0.35, evidence: ShotDistanceEvidence.unavailable),
        ShotActionResult.unavailable);
    expect(decide(0.35), ShotActionResult.moveCloser);
    expect(decide(0.85), ShotActionResult.moveFarther);
  });
}
