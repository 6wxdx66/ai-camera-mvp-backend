import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:photo_app/vision/guidance_admission.dart';
import 'package:photo_app/vision/guidance_eligibility.dart';
import 'package:photo_app/vision/pose_validity.dart';
import 'package:photo_app/vision/vision_event.dart';
import 'package:photo_app/vision/vision_pose_stabilizer.dart';
import 'package:photo_app/vision/vision_session_controller.dart';
import 'package:photo_app/vision/vision_timeline.dart';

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

List<VisionKeypoint> _points({
  required bool half,
  double shift = 0,
  Map<String, (double, double)> layout = _body,
}) =>
    [
      for (final e in layout.entries)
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
  VisionResultEvent? latestFrame;
  late PoseValidity latestValidity;

  GuidanceEligibility get value =>
      tracker.snapshot(Duration(milliseconds: now));

  GuidanceAdmission get admission => GuidanceAdmission.evaluate(
      eligibility: value, currentFrame: latestFrame, evidence: latestValidity);

  void frame(int id, int native, int at,
      {bool half = false,
      bool empty = false,
      double shift = 0,
      String? from,
      int? fromGeometry,
      int? validUntil,
      int? observedAt,
      Map<String, (double, double)> layout = _body,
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
                    keypoints:
                        _points(half: half, shift: shift, layout: layout))
              ]);
    latestFrame = event;
    latestValidity = const PoseValidityEvaluator().evaluate(
        result: event,
        geometry: _geometry(session, geometry),
        sessionId: session,
        fresh: true);
    tracker.observe(
        frame: event,
        sessionId: session,
        geometryId: geometry,
        validity: latestValidity,
        receipt: Duration(milliseconds: at),
        now: Duration(milliseconds: now),
        deadline: Duration(milliseconds: validUntil ?? at + 410));
  }
}

void main() {
  test('confirmed alone cannot authorize even hypothetical guidance', () {
    final confirmed = _Scenario()
      ..frame(1, 1000, 0)
      ..frame(2, 1220, 220)
      ..frame(3, 1320, 320);
    final current = _Scenario()..frame(4, 1480, 480);
    GuidanceAdmission evaluate(
            PoseValidity evidence, VisionResultEvent? frame) =>
        GuidanceAdmission.evaluate(
            eligibility: confirmed.value,
            currentFrame: frame,
            evidence: evidence);

    var decision = evaluate(current.latestValidity, current.latestFrame);
    expect(
        decision.position.reason, GuidanceAdmissionReason.rawEvidenceMismatch);
    expect(
        decision.fullBody.reason, GuidanceAdmissionReason.rawEvidenceMismatch);
    decision = evaluate(current.latestValidity, null);
    expect(decision.position.reason,
        GuidanceAdmissionReason.rawEvidenceUnavailable);
    current.frame(5, 1600, 600, empty: true);
    decision = evaluate(current.latestValidity, current.latestFrame);
    expect(decision.position.reason,
        GuidanceAdmissionReason.rawEvidenceInsufficient);
    expect(decision.fullBody.reason,
        GuidanceAdmissionReason.rawEvidenceInsufficient);
  });

  final usableLayouts = {
    'standing': _body,
    'arms raised': {
      ..._body,
      'leftElbow': (.34, .24),
      'rightElbow': (.66, .24),
      'leftWrist': (.37, .11),
      'rightWrist': (.63, .11),
    },
    'side-on': {
      for (final e in _body.entries)
        e.key: (.5 + (e.value.$1 - .5) * .08, e.value.$2),
    },
    'distant': {
      for (final e in _body.entries)
        e.key: (.5 + (e.value.$1 - .5) * .04, .5 + (e.value.$2 - .5) * .04),
    },
  };
  for (final layout in usableLayouts.entries) {
    test('${layout.key} can pass both hypothetical gates with formal off', () {
      final s = _Scenario()..frame(1, 1000, 0, layout: layout.value);
      expect(s.admission.wouldAdmitPosition, isFalse);
      expect(s.admission.wouldAdmitFullBody, isFalse);
      s.frame(2, 1220, 220, layout: layout.value);
      expect(s.admission.wouldAdmitPosition, isTrue);
      expect(s.admission.wouldAdmitFullBody, isFalse);
      s.frame(3, 1320, 320, layout: layout.value);
      expect(s.admission.wouldAdmitPosition, isTrue);
      expect(s.admission.wouldAdmitFullBody, isTrue);
      expect(s.admission.positionEnabled, isFalse);
      expect(s.admission.fullBodyEnabled, isFalse);
    });
  }

  test(
      'half body preserves only position; local and empty evidence revoke both',
      () {
    final legs = {
      for (final e in _body.entries)
        if (e.key.endsWith('Hip') ||
            e.key.endsWith('Knee') ||
            e.key.endsWith('Ankle'))
          e.key: e.value,
    };
    final s = _Scenario()
      ..frame(1, 1000, 0, half: true)
      ..frame(2, 1220, 220, half: true);
    expect(s.admission.wouldAdmitPosition, isTrue);
    expect(s.admission.wouldAdmitFullBody, isFalse);
    s.frame(3, 1380, 380);
    s.frame(4, 1540, 540);
    s.frame(5, 1700, 700);
    expect(s.admission.wouldAdmitFullBody, isTrue);
    s.frame(6, 1860, 860, half: true);
    expect(s.admission.wouldAdmitFullBody, isFalse);
    expect(s.admission.fullBody.candidateReason, GuidanceReason.partialBody);
    expect(s.admission.wouldAdmitPosition, isTrue);

    s.frame(7, 2020, 1020, layout: legs);
    expect(s.admission.wouldAdmitPosition, isFalse);
    expect(s.admission.wouldAdmitFullBody, isFalse);
    s.frame(8, 2180, 1180);
    expect(s.admission.wouldAdmitPosition, isFalse);
    s.frame(9, 2400, 1400);
    s.frame(10, 2560, 1560);
    expect(s.admission.wouldAdmitFullBody, isTrue);
    s.frame(11, 2720, 1720, empty: true);
    expect(s.admission.wouldAdmitPosition, isFalse);
    expect(s.admission.wouldAdmitFullBody, isFalse);
    expect(s.admission.position.candidateReason, GuidanceReason.noSubject);
    s.frame(12, 2880, 1880);
    expect(s.admission.wouldAdmitPosition, isFalse);
    expect(s.admission.wouldAdmitFullBody, isFalse);
    expect(s.value.position.frames, 1);
    s.frame(13, 3100, 2100);
    s.frame(14, 3260, 2260);
    expect(s.admission.wouldAdmitPosition, isTrue);
    expect(s.admission.wouldAdmitFullBody, isTrue);
  });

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
    final defaultController = VisionSessionController(elapsed: () => elapsed);
    expect(defaultController.guidanceAdmission.position.reason,
        GuidanceAdmissionReason.trackingInactive);
    expect(defaultController.guidanceAdmission.positionEnabled, isFalse);
    expect(defaultController.guidanceAdmission.fullBodyEnabled, isFalse);
    defaultController.dispose();
    final trace = VisionTimeline(elapsed: () => elapsed);
    final v = VisionSessionController(elapsed: () => elapsed, timeline: trace);
    Map<String, Object?> event(int index, int seq, String session) => {
          ...Map<String, Object?>.from(events[index] as Map),
          'sessionId': session,
          'eventSeq': seq
        };
    Map<String, Object?> fullFrame(int id, int native, String session,
            {int geometry = 1}) =>
        {
          ...event(11, id + 2, session),
          'frameId': id,
          'geometryId': geometry,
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
                        'y': p.position!.y,
                      })
                  .toList(),
            }
          ],
        };
    for (final boundary in [
      'zoom',
      'geometryEvent',
      'lensSwitch',
      'orientationChange',
      'aspectChange',
      'background',
      'sessionStopped',
      'sessionChanged',
      'expiry',
    ]) {
      elapsed = Duration.zero;
      trace.reset();
      v.beginBinding();
      v.dispatch(event(0, 1, boundary));
      v.dispatch(event(1, 2, boundary));
      v.confirmSession(boundary);
      for (var id = 1; id <= 3; id++) {
        final native = 1000 + (id - 1) * 220;
        elapsed = Duration(milliseconds: (id - 1) * 220);
        v.dispatch(fullFrame(id, native, boundary));
      }
      expect(v.guidanceEligibility!.fullBody.state, GuidanceState.confirmed,
          reason: boundary);
      final admitted = v.guidanceAdmission.toJson();
      expect(v.guidanceAdmission.wouldAdmitPosition, isTrue);
      expect(v.guidanceAdmission.wouldAdmitFullBody, isTrue);
      expect(v.guidanceAdmission.positionEnabled, isFalse);
      expect(v.guidanceAdmission.fullBodyEnabled, isFalse);
      expect(v.diagnostics()['guidanceAdmission'], admitted);
      final rejectedEmpties = [
        fullFrame(4, 1600, 'old-session'),
        fullFrame(4, 1600, boundary, geometry: 0),
        {...fullFrame(3, 1600, boundary), 'eventSeq': 6},
        {...fullFrame(2, 1600, boundary), 'eventSeq': 6},
        {...fullFrame(4, 1600, boundary), 'eventSeq': 4},
      ];
      for (final message in rejectedEmpties) {
        v.dispatch({...message, 'subjects': []});
        expect(v.result?.frameId, 3);
        expect(v.guidanceAdmission.toJson(), admitted);
      }
      final filter = VisionPoseStabilizer();
      final stableEvidence = v.guidanceEligibility!.toJson();
      filter.update(v.result, enabled: true);
      expect(v.guidanceEligibility!.toJson(), stableEvidence);
      expect(v.guidanceAdmission.toJson(), admitted);
      filter.update(v.result, enabled: false);
      expect(v.guidanceEligibility!.toJson(), stableEvidence);
      if (boundary == 'zoom') {
        v.beginGeometryChange();
      } else if (boundary == 'geometryEvent') {
        v.dispatch({...event(1, 6, boundary), 'geometryId': 2});
        v.dispatch(fullFrame(5, 1700, boundary));
      } else if (boundary == 'lensSwitch') {
        v.beginBinding(reason: boundary);
      } else if (boundary == 'sessionChanged') {
        v.confirmSession('new-session');
      } else if (boundary == 'expiry') {
        elapsed += const Duration(milliseconds: 410);
        expect(v.result, isNotNull);
        expect(v.guidanceAdmission.wouldAdmitPosition, isFalse);
        expect(v.guidanceAdmission.fullBody.candidateReason,
            GuidanceReason.expired);
        await tester.pump(const Duration(milliseconds: 410));
        expect(v.result, isNull);
      } else {
        v.stop(reason: boundary);
      }
      expect(v.guidanceEligibility!.position.state, GuidanceState.unavailable);
      expect(v.guidanceEligibility!.fullBody.frames, 0);
      expect(v.guidanceAdmission.wouldAdmitPosition, isFalse);
      expect(v.guidanceAdmission.wouldAdmitFullBody, isFalse);
      final critical = (trace.export()['critical'] as Map)['events'] as List;
      final transitions = critical
          .where((e) => e['eventType'] == 'guidanceEligibility')
          .toList();
      expect(transitions.first['guidanceAdmission']['position']['wouldAdmit'],
          isTrue,
          reason: boundary);
      expect(transitions.last['guidanceAdmission']['position']['wouldAdmit'],
          isFalse,
          reason: boundary);
      final lateFrame = boundary == 'expiry' ? 3 : 6;
      v.dispatch({...fullFrame(lateFrame, 1800, boundary), 'eventSeq': 9});
      expect(v.result, isNull, reason: boundary);
      expect(v.guidanceAdmission.wouldAdmitPosition, isFalse);
      expect(v.guidanceAdmission.wouldAdmitFullBody, isFalse);
      if (boundary == 'expiry') {
        v.dispatch(fullFrame(4, 1860, boundary));
        expect(v.guidanceEligibility!.position.frames, 1);
        expect(v.guidanceAdmission.wouldAdmitPosition, isFalse);
        expect(v.guidanceAdmission.wouldAdmitFullBody, isFalse);
      }
    }
    v.dispose();
  });
}
