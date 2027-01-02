import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:photo_app/camera/shot_alignment_decision.dart';

const hidden = ShotAlignmentState.hidden;
const aligning = ShotAlignmentState.aligning;
const aligned = ShotAlignmentState.aligned;

void main() {
  // V12 candidate values for tests only.
  final thresholds = ShotAlignmentThresholds(enterRatio: .04, exitRatio: .07);
  const portrait = Rect.fromLTWH(0, 0, 400, 800);
  ShotAlignmentDecision decide(
    Offset? subject, {
    Offset? target = Offset.zero,
    Rect? preview = portrait,
    ShotAlignmentState previous = hidden,
    bool valid = true,
    bool reset = false,
    ShotAlignmentThresholds? config,
  }) =>
      decideShotAlignment(
          subject: subject,
          target: target,
          visiblePreview: preview,
          evidenceValid: valid,
          previousState: previous,
          resetHistory: reset,
          thresholds: config ?? thresholds);

  test('distance uses actual width and height and the same short side', () {
    for (final (point, pixels, ratio) in [
      (Offset.zero, 0, 0.0),
      (const Offset(.04, 0), 16, .04),
      (const Offset(0, .02), 16, .04),
      (const Offset(0, .04), 32, .08),
      (const Offset(.03, .02), 20, .05),
      (const Offset(0, 1), 800, 2.0),
    ]) {
      final result = decide(point);
      expect(result.pixelDistance, closeTo(pixels, 1e-12));
      expect(result.normalizedDistance, closeTo(ratio, 1e-14));
      expect(result.state, ratio <= .04 ? aligned : aligning);
    }
  });

  test('boundaries are inclusive with only floating-point rounding tolerance',
      () {
    const target = Offset(.5, .5);
    for (final (offset, previous, expected) in [
      (.04 - 1e-9, aligning, aligned),
      (.04, aligning, aligned),
      (.04 + 1e-9, aligning, aligning),
      (.07 - 1e-9, aligned, aligned),
      (.07, aligned, aligned),
      (.07 + 1e-9, aligned, aligning),
      (.055, aligning, aligning),
      (.055, aligned, aligned),
    ]) {
      expect(
          decide(Offset(.5 + offset, .5), target: target, previous: previous)
              .state,
          expected,
          reason: 'offset $offset, previous $previous');
    }
  });

  test('specified distance sequence preserves hysteresis and can re-enter', () {
    var previous = hidden;
    final actual = <ShotAlignmentState>[];
    for (final ratio in [.12, .06, .04, .05, .065, .07, .08, .05, .03]) {
      previous = decide(Offset(ratio, 0), previous: previous).state;
      actual.add(previous);
    }
    expect(actual, [
      aligning,
      aligning,
      aligned,
      aligned,
      aligned,
      aligned,
      aligning,
      aligning,
      aligned,
    ]);
  });

  test('invalid evidence clears history and explicit scope resets use entry',
      () {
    var previous = hidden;
    final actual = <ShotAlignmentState>[];
    for (final (ratio, valid) in [
      (.03, true),
      (.03, false),
      (.05, true),
      (.03, true)
    ]) {
      previous =
          decide(Offset(ratio, 0), previous: previous, valid: valid).state;
      actual.add(previous);
    }
    expect(actual, [aligned, hidden, aligning, aligned]);
    const subject = Offset(.055, 0);
    final targetA = decide(subject, target: subject);
    expect(targetA.state, aligned);
    expect(
        decide(subject, previous: targetA.state, reset: true).state, aligning);
    expect(decide(subject, previous: targetA.state).state, aligned);
    expect(
        decide(subject,
                previous: targetA.state,
                reset: true,
                preview: const Rect.fromLTWH(20, 40, 400, 800))
            .state,
        aligning);
    expect(decide(subject, previous: hidden).state, aligning);
  });

  test('mirror, quarter turn, offset and DPR preserve equivalent distances',
      () {
    const first = Offset(.2, .4);
    const second = Offset(.5, .55);
    final base = decide(first, target: second);
    for (final (subject, target, preview, scale) in [
      (first, second, const Rect.fromLTWH(30, 100, 400, 800), 1),
      (first, second, const Rect.fromLTWH(2e10, 1e10, 1000, 2000), 2.5),
      (const Offset(.8, .4), const Offset(.5, .55), portrait, 1),
      (
        const Offset(.6, .2),
        const Offset(.45, .5),
        const Rect.fromLTWH(0, 0, 800, 400),
        1
      ),
    ]) {
      final sample = decide(subject, target: target, preview: preview);
      expect(sample.pixelDistance, closeTo(base.pixelDistance! * scale, 1e-10));
      expect(
          sample.normalizedDistance, closeTo(base.normalizedDistance!, 1e-14));
      expect(sample.state, base.state);
    }
    final square = decide(const Offset(1, 1),
        preview: const Rect.fromLTWH(0, 0, 400, 400));
    expect(square.normalizedDistance, closeTo(1.4142135623730951, 1e-14));
  });

  test('invalid inputs hide with no synthetic distance', () {
    const absent =
        (state: hidden, pixelDistance: null, normalizedDistance: null);
    for (final point in [
      null,
      const Offset(double.nan, 0),
      const Offset(0, double.infinity),
      const Offset(-.001, .5),
      const Offset(.5, 1.001),
    ]) {
      expect(decide(point, previous: aligned), absent);
      expect(decide(Offset.zero, target: point, previous: aligned), absent);
    }
    for (final preview in [
      null,
      Rect.zero,
      const Rect.fromLTWH(0, 0, 0, 400),
      const Rect.fromLTWH(0, 0, 400, -1),
      const Rect.fromLTRB(0, 0, double.infinity, 400),
      const Rect.fromLTRB(double.nan, 0, 400, 400),
      const Rect.fromLTRB(-1e308, 0, 1e308, 400),
      const Rect.fromLTWH(0, 0, 1e308, 1e-308),
    ]) {
      expect(decide(const Offset(1, 1), preview: preview, previous: aligned),
          absent);
    }
    expect(decide(Offset.zero, valid: false, previous: aligned), absent);
  });

  test('thresholds validate at runtime and calls do not remember inputs', () {
    for (final (enter, exit) in [
      (0.0, .07),
      (-.04, .07),
      (.04, -.07),
      (.07, .04),
      (.04, .04),
      (.04, double.infinity),
      (double.infinity, .07),
      (double.nan, .07),
      (.04, double.nan),
    ]) {
      expect(() => ShotAlignmentThresholds(enterRatio: enter, exitRatio: exit),
          throwsArgumentError);
    }
    final alternate = ShotAlignmentThresholds(enterRatio: .06, exitRatio: .09);
    const point = Offset(.05, 0);
    final before = decide(point);
    expect(before.state, aligning);
    expect(decide(point, config: alternate).state, aligned);
    expect(decide(point, previous: aligned).state, aligned);
    expect(decide(point), before);
  });
}
