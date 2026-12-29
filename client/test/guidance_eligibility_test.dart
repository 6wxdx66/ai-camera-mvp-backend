import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:photo_app/vision/guidance_eligibility.dart';
import 'package:photo_app/vision/pose_validity.dart';
import 'package:photo_app/vision/vision_event.dart';
import 'package:photo_app/vision/vision_pose_stabilizer.dart';
import 'package:photo_app/vision/vision_session_controller.dart';

// Synthetic points exercise policy, without reproducing any device frame.
const _body = <String, (double, double)>{
  'nose': (.50, .20),
  'leftShoulder': (.39, .32),
  'rightShoulder': (.61, .32),
  'leftHip': (.45, .54),
  'rightHip': (.55, .54),
  'leftKnee': (.44, .70),
  'rightKnee': (.56, .70),
  'leftAnkle': (.43, .87),
  'rightAnkle': (.57, .87),
};

List<VisionKeypoint> _points({required bool half, double shift = 0}) => [
      for (final e in _body.entries)
        if (!half || !(e.key.endsWith('Knee') || e.key.endsWith('Ankle')))
          VisionKeypoint(
              name: e.key,
              valid: true,
              position: VisionPoint(e.value.$1 + shift, e.value.$2)),
    ];

VisionEventHeader _header(String s) =>
    VisionEventHeader(version: 1, sessionId: s, eventSeq: 1, emittedAtMs: 1);

VisionGeometryEvent _geometry(String s, int id) => VisionGeometryEvent(
      _header(s),
      geometryId: id,
      lens: VisionLens.back,
      aspectRatio: VisionAspectRatio.fourThree,
      analysisSizePx: const VisionPixelSize(480, 640),
      analysisCropPx: const VisionRect(0, 0, 480, 640),
      rotationDegrees: 0,
      space: VisionCoordinateSpace.uprightCropNormalized,
      previewMirrored: false,
      previewSizePx: const VisionPixelSize(480, 640),
      contentRectPx: const VisionRect(0, 0, 480, 640),
      toPreviewPx: const [480, 0, 0, 0, 640, 0, 0, 0, 1],
    );

class _Scenario {
  final tracker = GuidanceEligibilityTracker();
  String session = 'current';
  int geometry = 1;
  int now = 0;

  GuidanceEligibility get value =>
      tracker.snapshot(Duration(milliseconds: now));

  void frame(int id, int native, int at,
      {bool half = false,
      bool empty = false,
      double shift = 0,
      String? from,
      int? fromGeometry,
      int? validUntil,
      int? observedAt,
      VisionResultStatus status = VisionResultStatus.ok}) {
    now = observedAt ?? at;
    final event = VisionResultEvent(_header(from ?? session),
        geometryId: fromGeometry ?? geometry,
        frameId: id,
        frameReceivedAtMs: native,
        completedAtMs: native,
        status: status,
        subjects: empty
            ? []
            : [
                VisionSubject(
                    subjectId: 'person-1',
                    keypoints: _points(half: half, shift: shift))
              ]);
    final validity = const PoseValidityEvaluator().evaluate(
        result: event,
        geometry: _geometry(session, geometry),
        sessionId: session,
        fresh: true);
    tracker.observe(
        frame: event,
        sessionId: session,
        geometryId: geometry,
        validity: validity,
        receipt: Duration(milliseconds: at),
        now: Duration(milliseconds: now),
        deadline: Duration(milliseconds: validUntil ?? at + 410));
  }
}

void main() {
  test('a 194 ms synthetic false candidate burst never opens either gate', () {
    final s = _Scenario()..frame(31, 1000, 0);
    expect(s.value.position.state, GuidanceState.pending);
    expect(s.value.fullBody.state, GuidanceState.pending);
    s.frame(32, 1150, 120);
    s.now = 193;
    for (var i = 0; i < 10; i++) {
      expect(s.value.position.frames, 2);
      expect(s.value.position.state, GuidanceState.pending);
      expect(s.value.fullBody.state, GuidanceState.pending);
    }
    s.frame(33, 1300, 194, empty: true);
    expect(s.value.fullBody.state, GuidanceState.unavailable);
    expect(s.value.position.frames, 0);
    expect(s.value.lastReset, GuidanceReason.noSubject);
  });

  test('real frame gaps are allowed; both clocks and independent frames matter',
      () {
    final s = _Scenario()..frame(1, 1000, 0);
    s.frame(4, 1220, 220);
    expect(s.value.position.state, GuidanceState.confirmed);
    expect(s.value.fullBody.state, GuidanceState.pending);
    s.frame(9, 1450, 450);
    expect(s.value.fullBody.state, GuidanceState.confirmed);
    final dense = _Scenario()..frame(1, 1000, 0, observedAt: 10);
    dense.frame(2, 1150, 1, observedAt: 10);
    dense.frame(3, 1300, 2, observedAt: 10);
    expect(dense.value.fullBody.reason, GuidanceReason.insufficientDuration);
    dense.now = 360;
    expect(dense.value.position.state, GuidanceState.pending);
    expect(dense.value.position.spanMs, 2);
    final slowNative = _Scenario()..frame(1, 1000, 0);
    slowNative.frame(2, 1100, 240);
    expect(
        slowNative.value.position.reason, GuidanceReason.insufficientDuration);
  });

  test('half body opens position only and interrupts full-body confirmation',
      () {
    final s = _Scenario()..frame(1, 1000, 0, half: true);
    s.frame(2, 1220, 220, half: true);
    expect(s.value.position.state, GuidanceState.confirmed);
    expect(s.value.fullBody.state, GuidanceState.unavailable);
    s.frame(3, 1440, 440);
    s.frame(4, 1660, 660);
    s.frame(5, 1880, 880);
    expect(s.value.fullBody.state, GuidanceState.confirmed);
    s.frame(6, 2100, 1100, half: true);
    expect(s.value.fullBody.state, GuidanceState.unavailable);
    expect(s.value.position.state, GuidanceState.confirmed);
    s.frame(7, 2320, 1320);
    expect(s.value.fullBody.frames, 1);
    s.frame(8, 2540, 1540, empty: true);
    s.frame(9, 2760, 1760);
    expect(s.value.position.frames, 1);
    expect(s.value.position.state, GuidanceState.pending);
  });

  test('rejects do not replace current evidence; real resets do', () {
    final s = _Scenario()..frame(4, 1000, 0);
    s.frame(4, 1130, 100);
    s.frame(2, 1160, 120);
    s.frame(5, 1200, 130, from: 'older');
    s.frame(5, 1220, 140, fromGeometry: 0);
    s.frame(5, 1230, 150, validUntil: 150);
    s.frame(5, 1240, 160, status: VisionResultStatus.skipped);
    expect(s.value.position.frames, 1);
    s.frame(5, 1220, 220);
    expect(s.value.position.state, GuidanceState.confirmed);
    s.frame(6, 1440, 440, shift: .30);
    expect(s.value.lastReset, GuidanceReason.subjectChanged);
    expect(s.value.position.frames, 1);
    s.frame(7, 1800, 800, shift: .30);
    expect(s.value.lastReset, GuidanceReason.discontinuity);
    expect(s.value.position.frames, 1);
    s.geometry++;
    s.frame(8, 1990, 990);
    expect(s.value.lastReset, GuidanceReason.geometryChanged);
    s.session = 'new';
    s.frame(1, 2200, 1200);
    expect(s.value.lastReset, GuidanceReason.sessionChanged);
    expect(s.value.position.frames, 1);
    s.now = 1610;
    expect(s.value.position.reason, GuidanceReason.expired);
    s.frame(2, 2630, 1630);
    expect(s.value.position.frames, 1);
  });

  testWidgets(
      'controller clears guidance on actual geometry and lifecycle paths',
      (tester) async {
    final events = jsonDecode(
            File('test/fixtures/w05_b1_native_events.json').readAsStringSync())
        as List;
    var elapsed = Duration.zero;
    final v =
        VisionSessionController(elapsed: () => elapsed, trackGuidance: true);
    Map<String, Object?> event(int index, int seq, String session) => {
          ...Map<String, Object?>.from(events[index] as Map),
          'sessionId': session,
          'eventSeq': seq
        };
    for (final boundary in [
      'zoom',
      'lensSwitch',
      'orientationChange',
      'aspectChange',
      'background',
      'sessionStopped'
    ]) {
      elapsed = Duration.zero;
      v.beginBinding();
      v.dispatch(event(0, 1, boundary));
      v.dispatch(event(1, 2, boundary));
      v.confirmSession(boundary);
      for (var id = 1; id <= 3; id++) {
        final native = 1000 + (id - 1) * 220;
        elapsed = Duration(milliseconds: (id - 1) * 220);
        v.dispatch({
          ...event(11, id + 2, boundary),
          'frameId': id,
          'geometryId': 1,
          'frameReceivedAtMs': native,
          'completedAtMs': native + 35,
          'emittedAtMs': native + 40,
          'status': 'ok',
          'subjects': [
            {
              'subjectId': 'person',
              'keypoints': _points(half: false)
                  .map((p) => {
                        'name': p.name,
                        'valid': true,
                        'x': p.position!.x,
                        'y': p.position!.y
                      })
                  .toList(),
            }
          ],
        });
      }
      expect(v.guidanceEligibility!.fullBody.state, GuidanceState.confirmed,
          reason: boundary);
      final filter = VisionPoseStabilizer();
      final stableEvidence = v.guidanceEligibility!.toJson();
      filter.update(v.result, enabled: true);
      expect(v.guidanceEligibility!.toJson(), stableEvidence);
      filter.update(v.result, enabled: false);
      expect(v.guidanceEligibility!.toJson(), stableEvidence);
      if (boundary == 'zoom') {
        v.beginGeometryChange();
      } else if (boundary == 'lensSwitch') {
        v.beginBinding(reason: boundary);
      } else {
        v.stop(reason: boundary);
      }
      expect(v.guidanceEligibility!.position.state, GuidanceState.unavailable);
      expect(v.guidanceEligibility!.fullBody.frames, 0);
    }
    v.dispose();
  });
}
