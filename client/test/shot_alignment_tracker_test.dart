import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:photo_app/camera/shot_alignment_decision.dart';
import 'package:photo_app/camera/shot_alignment_tracker.dart';

const _hidden = ShotAlignmentState.hidden;
const _aligning = ShotAlignmentState.aligning;
const _aligned = ShotAlignmentState.aligned;
const _preview = Rect.fromLTWH(30, 70, 300, 400);
Duration _ms(int n) => Duration(milliseconds: n);

// Synthetic V12 candidates only.
ShotAlignmentStability _config(
        {int required = 3, Duration gap = const Duration(milliseconds: 350)}) =>
    ShotAlignmentStability(
        thresholds: ShotAlignmentThresholds(enterRatio: .04, exitRatio: .07),
        requiredObservations: required,
        maxObservationGap: gap);

class _Feed {
  _Feed({int required = 3})
      : tracker = ShotAlignmentTracker(_config(required: required)) {
    scope = tracker.beginScope(sessionId: 'A', targetId: 'left', geometryId: 1);
  }

  final ShotAlignmentTracker tracker;
  late ShotAlignmentScope scope;

  ShotAlignmentSnapshot frame(
    int id,
    double ratio, {
    required int receipt,
    int? now,
    int? deadline,
    bool valid = true,
    bool missingSubject = false,
    bool missingTarget = false,
    Rect? preview = _preview,
    ShotAlignmentScope? from,
    Offset target = const Offset(0, .5),
  }) =>
      tracker.observe(
          ShotAlignmentObservation(
              scope: from ?? scope,
              frameId: id,
              subject:
                  missingSubject ? null : Offset(target.dx + ratio, target.dy),
              target: missingTarget ? null : target,
              visiblePreview: preview,
              evidenceValid: valid,
              receivedAt: _ms(receipt),
              deadline: _ms(deadline ?? receipt + 500)),
          now: _ms(now ?? receipt));

  ShotAlignmentSnapshot confirm({int start = 0, int firstId = 1}) {
    frame(firstId, .03, receipt: start);
    frame(firstId + 1, .02, receipt: start + 10);
    return frame(firstId + 2, .03, receipt: start + 20);
  }
}

void _expectHidden(
    ShotAlignmentSnapshot value, ShotAlignmentHiddenReason reason) {
  expect(value.state, _hidden);
  expect(value.hiddenReason, reason);
  expect(value.observation, isNull);
  expect(value.pixelDistance, isNull);
  expect(value.normalizedDistance, isNull);
  expect(value.confirmationCount, 0);
}

void main() {
  for (final (label, ratios, states, counts) in [
    (
      'A confirmation and exit',
      [.12, .03, .02, .03, .05, .065, .07, .08],
      [
        _aligning,
        _aligning,
        _aligning,
        _aligned,
        _aligned,
        _aligned,
        _aligned,
        _aligning
      ],
      [0, 1, 2, 3, 3, 3, 3, 0]
    ),
    (
      'B transient crossings',
      [.12, .03, .09, .02, .08],
      List.filled(5, _aligning),
      [0, 1, 0, 1, 0]
    ),
    (
      'C pending samples must use the entry threshold',
      [.03, .06, .05, .03, .02, .03],
      [...List.filled(5, _aligning), _aligned],
      [1, 0, 0, 1, 2, 3]
    ),
    (
      'D invalid evidence restarts confirmation',
      [.03, .02, .03, null, .03, .03, .03],
      [_aligning, _aligning, _aligned, _hidden, _aligning, _aligning, _aligned],
      [1, 2, 3, 0, 1, 2, 3]
    ),
  ]) {
    test(label, () {
      final feed = _Feed();
      for (final (i, ratio) in ratios.indexed) {
        final snapshot = feed.frame(i + 1, ratio ?? .03,
            valid: ratio != null, receipt: i * 10);
        expect(snapshot.state, states[i], reason: 'sample ${i + 1}');
        expect(snapshot.confirmationCount, counts[i]);
        expect(snapshot.normalizedDistance,
            ratio == null ? isNull : closeTo(ratio, 1e-10));
      }
    });
  }

  test('E frame 10 repeats are ignored even with changed timing and evidence',
      () {
    final feed = _Feed();
    final first = feed.frame(10, .03, receipt: 0);
    expect(feed.frame(10, .05, receipt: 10, valid: false), first);
    expect(feed.frame(10, .03, receipt: 20), first);
    expect(first.confirmationCount, 1);
    expect(feed.frame(11, .03, receipt: 30).state, _aligning);
    final confirmed = feed.frame(12, .03, receipt: 40);
    expect(confirmed.state, _aligned);
    expect(feed.frame(9, .12, receipt: 50, valid: false), confirmed);
  });

  test('F target change clears hysteresis and rejects delayed old target', () {
    final feed = _Feed();
    expect(feed.confirm().state, _aligned);
    final old = feed.scope;
    feed.scope = feed.tracker
        .beginScope(sessionId: 'A', targetId: 'right', geometryId: 1);
    final next = feed.frame(4, .055, receipt: 35, target: const Offset(.3, .5));
    expect(next.state, _aligning);
    expect(next.confirmationCount, 0);
    expect(feed.frame(5, .03, receipt: 45, valid: false, from: old), next);
  });

  test('config validates and one observation agrees with the single decision',
      () {
    for (final required in [0, -1]) {
      expect(() => _config(required: required), throwsArgumentError);
    }
    for (final gap in [Duration.zero, _ms(-1)]) {
      expect(() => _config(gap: gap), throwsArgumentError);
    }
    final feed = _Feed(required: 1);
    var previous = _hidden;
    for (final (i, ratio) in [.04, .07, .070001, .040001, .039999].indexed) {
      final direct = decideShotAlignment(
          subject: Offset(ratio, .5),
          target: const Offset(0, .5),
          visiblePreview: _preview,
          evidenceValid: true,
          previousState: previous,
          thresholds: feed.tracker.config.thresholds);
      final observed = feed.frame(i, ratio, receipt: i * 10);
      expect(observed.state, direct.state);
      expect(observed.pixelDistance, direct.pixelDistance);
      expect(observed.normalizedDistance, direct.normalizedDistance);
      previous = direct.state;
    }
    expect(previous, _aligned);
    final two = _Feed(required: 2);
    expect(two.frame(1, .04, receipt: 0).state, _aligning);
    expect(two.frame(2, .04, receipt: 1).state, _aligned);
  });

  test('gap limit is inclusive; a longer gap also removes stable hysteresis',
      () {
    final feed = _Feed();
    expect(feed.frame(1, .04, receipt: 0).confirmationCount, 1);
    expect(feed.frame(5, .04, receipt: 350).confirmationCount, 2);
    expect(feed.frame(9, .04, receipt: 700).state, _aligned);
    final afterGap = feed.frame(10, .055, receipt: 1051);
    expect(afterGap.state, _aligning);
    expect(afterGap.confirmationCount, 0);
    expect(feed.frame(12, .03, receipt: 1060).confirmationCount, 1);
    expect(feed.frame(13, .03, receipt: 1411).confirmationCount, 1);
  });

  test('deadline expires even without a new frame and repeats do not extend it',
      () {
    final feed = _Feed(required: 1);
    final first = feed.frame(10, .03, receipt: 0, deadline: 100);
    expect(feed.tracker.snapshot(_ms(99)), first);
    expect(feed.frame(10, .03, receipt: 99, deadline: 999), first);
    _expectHidden(
        feed.tracker.snapshot(_ms(100)), ShotAlignmentHiddenReason.expired);
    _expectHidden(
        feed.frame(10, .03, receipt: 110), ShotAlignmentHiddenReason.expired);
    expect(feed.frame(11, .055, receipt: 120).state, _aligning);
    _expectHidden(feed.frame(12, .03, receipt: 125, now: 150, deadline: 149),
        ShotAlignmentHiddenReason.expired);
  });

  test(
      'continuity uses receipt and previous deadline rather than processing time',
      () {
    final feed = _Feed();
    feed.frame(1, .03, receipt: 0, deadline: 45);
    expect(
        feed
            .frame(2, .03, receipt: 40, now: 51, deadline: 100)
            .confirmationCount,
        2);
    expect(
        feed.frame(3, .03, receipt: 100, deadline: 130).confirmationCount, 1);
    expect(feed.frame(4, .03, receipt: 140).confirmationCount, 1);
    _expectHidden(feed.frame(5, .03, receipt: 160, now: 170, deadline: 170),
        ShotAlignmentHiddenReason.expired);
  });

  test(
      'greater frame IDs with backwards or future receipt cannot replace state',
      () {
    final feed = _Feed();
    final first = feed.frame(1, .03, receipt: 10);
    expect(feed.frame(2, .15, receipt: 9, now: 11), first);
    expect(feed.frame(2, .03, receipt: 12), first);
    expect(feed.frame(3, .03, receipt: 19, now: 13), first);
    expect(feed.frame(3, .03, receipt: 19), first);
    expect(feed.frame(4, .03, receipt: 20).confirmationCount, 2);
    expect(() => feed.tracker.snapshot(_ms(19)), throwsArgumentError);
    expect(feed.frame(5, .03, receipt: 21).state, _aligned);
  });

  test('geometry, new session and reused labels all require a new activation',
      () {
    final feed = _Feed();
    feed.confirm(firstId: 10);
    final oldGeometry = feed.scope;
    feed.scope = feed.tracker
        .beginScope(sessionId: 'A', targetId: 'left', geometryId: 2);
    _expectHidden(feed.tracker.snapshot(_ms(21)),
        ShotAlignmentHiddenReason.awaitingObservation);
    final afterGeometry = feed.frame(13, .055, receipt: 22);
    expect(afterGeometry.state, _aligning);
    expect(feed.frame(14, .03, receipt: 23, from: oldGeometry), afterGeometry);

    final oldSession = feed.scope;
    feed.scope = feed.tracker
        .beginScope(sessionId: 'B', targetId: 'left', geometryId: 2);
    final afterSession = feed.frame(1, .03, receipt: 24);
    expect(afterSession.confirmationCount, 1);
    expect(feed.frame(15, .03, receipt: 25, from: oldSession), afterSession);
    expect(feed.tracker.invalidate(oldSession, now: _ms(26)), afterSession);

    feed.scope = feed.tracker
        .beginScope(sessionId: 'A', targetId: 'left', geometryId: 1);
    _expectHidden(feed.frame(16, .03, receipt: 27, from: oldGeometry),
        ShotAlignmentHiddenReason.awaitingObservation);
    expect(feed.frame(1, .055, receipt: 28).state, _aligning);
  });

  test('unusable data or explicit invalidation immediately hides every field',
      () {
    for (final (ratio, missingSubject, missingTarget, preview) in [
      (double.nan, false, false, _preview),
      (.03, true, false, _preview),
      (.03, false, true, _preview),
      (.03, false, false, Rect.zero),
      (.03, false, false, null),
      (1.1, false, false, _preview),
    ]) {
      final feed = _Feed();
      feed.confirm();
      _expectHidden(
          feed.frame(4, ratio,
              receipt: 30,
              missingSubject: missingSubject,
              missingTarget: missingTarget,
              preview: preview),
          ShotAlignmentHiddenReason.invalidEvidence);
      _expectHidden(feed.frame(3, .03, receipt: 31),
          ShotAlignmentHiddenReason.invalidEvidence);
      expect(feed.frame(5, .03, receipt: 32).confirmationCount, 1);
    }
    final feed = _Feed();
    feed.confirm();
    _expectHidden(feed.tracker.invalidate(feed.scope, now: _ms(30)),
        ShotAlignmentHiddenReason.invalidated);
    _expectHidden(feed.frame(4, .03, receipt: 29, now: 31),
        ShotAlignmentHiddenReason.invalidated);
    _expectHidden(
        feed.frame(4, .03, receipt: 32), ShotAlignmentHiddenReason.invalidated);
    expect(feed.frame(5, .03, receipt: 33).confirmationCount, 1);
  });

  test('reads do not accumulate and confirmation stays bounded over time', () {
    final feed = _Feed();
    final first = feed.frame(1, .03, receipt: 0);
    for (var i = 1; i <= 20; i++) {
      expect(feed.tracker.snapshot(_ms(i)), first);
    }
    expect(feed.frame(2, .03, receipt: 21).state, _aligning);
    expect(feed.frame(3, .03, receipt: 22).state, _aligned);
    // Deliberately cross the 350 ms limit after the last confirmation.
    expect(feed.frame(4, .055, receipt: 400).state, _aligning);
    feed.confirm(start: 401, firstId: 5);
    for (var id = 8; id <= 1004; id++) {
      final current = feed.frame(id, .055, receipt: 423 + (id - 8) * 100);
      expect(current.state, _aligned);
      expect(current.confirmationCount, 3);
    }
  });
}
