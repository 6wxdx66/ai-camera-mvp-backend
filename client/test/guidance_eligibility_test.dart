import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:photo_app/vision/guidance_admission.dart';
import 'package:photo_app/vision/guidance_eligibility.dart';
import 'package:photo_app/vision/guidance_evidence_recorder.dart';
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
      bool includeInvalidPoint = false,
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
                VisionSubject(subjectId: 'person-1', keypoints: [
                  ..._points(half: half, shift: shift, layout: layout),
                  if (includeInvalidPoint)
                    const VisionKeypoint(name: 'rightEar', valid: false),
                ])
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
  test('evidence follows actual contributors and links independent losses', () {
    final s = _Scenario();
    final recorder = GuidanceEvidenceRecorder();
    void capture({int round = 1}) => recorder.observe(
          round: round,
          sessionAlias: 1,
          tMs: s.now,
          eligibility: s.value,
          admission: s.admission,
          validity: s.latestValidity,
          frame: s.latestFrame,
          geometry: _geometry(s.session, s.geometry),
        );
    List records() => recorder.export(includeRecords: true)['records'] as List;
    void sample(int id, int time, {bool half = false, bool empty = false}) {
      s.frame(id, 1000 + time, time, half: half, empty: empty);
      capture();
    }

    sample(10, 0, half: true);
    sample(13, 230, half: true);
    expect(
        records().single['changes'].single['contributionFrameIds'], [10, 13]);
    sample(17, 390);
    sample(22, 550);
    sample(29, 710);
    expect(
        records().last['changes'].single['contributionFrameIds'], [17, 22, 29]);
    expect(records().last['changes'].single['capability'], 'fullBody');
    sample(30, 870);
    expect(records().length, 2);
    sample(36, 1030, half: true);
    final loss = records().last['related'].single;
    expect(loss['frameId'], 36);
    expect(loss['changes'].single['types'],
        ['candidateRevoked', 'admissionRevoked']);
    expect(loss['changes'].single['confirmationId'], records().last['id']);
    expect(loss['changes'].single['durationMs'], 320);
    expect(s.admission.wouldAdmitPosition, isTrue);
    final frozen = recorder.export(includeRecords: true);
    recorder.resetRound();
    s.frame(37, 2190, 1190, half: true);
    capture(round: 2);
    expect(records(), isEmpty);
    s.frame(38, 2350, 1350, empty: true);
    capture(round: 2);
    expect(records().single['changes'].single['missingReason'],
        'confirmationOutsideRound');
    expect(records().single['frames'].single['nativeReceiveOffsetMs'], 160);
    expect((frozen['records'] as List).length, 2);
    expect(recorder.export().containsKey('records'), isFalse);
  });

  test(
      'merged evidence remains bounded and exports missing RAW fields faithfully',
      () {
    final s = _Scenario();
    final trace = VisionTimeline();
    final recorder = trace.guidanceEvidence;
    final layout = {
      ..._body,
      'leftEye': (.48, .19),
      'rightEye': (.52, .19),
      'leftElbow': (.34, .42),
      'rightElbow': (.66, .42),
      'leftWrist': (.33, .52),
      'rightWrist': (.67, .52),
      'leftEar': (.46, .22),
    };
    for (var i = 0; i < 14; i++) {
      for (var j = 0; j < 4; j++) {
        final t = 640 * i + 160 * j;
        s.frame(i * 20 + j * 3, 1000 + t, t,
            empty: j == 3, layout: layout, includeInvalidPoint: true);
        recorder.observe(
          round: 1,
          sessionAlias: 1,
          tMs: t,
          eligibility: s.value,
          admission: s.admission,
          validity: s.latestValidity,
          frame: s.latestFrame,
          geometry: _geometry(s.session, s.geometry),
        );
      }
    }
    final data = recorder.export(includeRecords: true);
    expect(data['retained'], 12);
    expect(data['overwritten'], 2);
    expect(data['triggerCount'], 28);
    final record = (data['records'] as List).last;
    expect(record['changes'].length, 2);
    expect(record['changes'].first['types'], ['reconfirmed']);
    expect(record['changes'].last['contributionFrameIds'], [260, 263, 266]);
    final point = record['frames'].first['keypoints'].first;
    expect(point.containsKey('inFrameLikelihood'), isFalse);
    final invalid = record['frames'].first['keypoints'].last;
    expect(invalid, {'name': 'rightEar', 'valid': false, 'x': null, 'y': null});
    for (var i = 0; i < 240; i++) {
      trace.note(i < 192 ? 'geometry' : 'result', 'synthetic',
          result: s.latestFrame, geometry: _geometry(s.session, s.geometry));
    }
    final evidenceBytes = utf8.encode(jsonEncode(data)).length;
    final documentBytes = utf8
        .encode(jsonEncode({
          'guidanceEvidence': data,
          'timeline': trace.export(),
        }))
        .length;
    expect(evidenceBytes, lessThan(128 * 1024));
    stdout.writeln('Synthetic export: $evidenceBytes evidence bytes, '
        '$documentBytes bytes with both full timeline rings');
  });

  test('a pending chain spanning a round exports only in-round points', () {
    final s = _Scenario();
    final recorder = GuidanceEvidenceRecorder();
    void capture(int round, int tMs) => recorder.observe(
        round: round,
        sessionAlias: 1,
        tMs: tMs,
        eligibility: s.value,
        admission: s.admission,
        validity: s.latestValidity,
        frame: s.latestFrame);
    s.frame(12, 1000, 0);
    capture(1, 0);
    recorder.resetRound();
    s.frame(17, 1160, 160);
    capture(2, 0);
    s.frame(22, 1320, 320);
    capture(2, 160);
    final record =
        (recorder.export(includeRecords: true)['records'] as List).single;
    final full = record['changes'].last;
    expect(full['contributionCount'], 3);
    expect(full['contributionFrameIds'], [17, 22]);
    expect(full['contributionsOmitted'], 1);
    expect(full['missingReason'], 'contributionsBeforeRoundOrUnavailable');
  });

  test('a reset drops earlier contributors and a blocked confirmation is kept',
      () {
    final s = _Scenario();
    final recorder = GuidanceEvidenceRecorder();
    for (final (id, t, shift) in [
      (1, 0, 0.0),
      (4, 160, .32),
      (7, 320, .32),
      (11, 480, .32),
      (15, 910, .32),
      (17, 1070, .32),
      (19, 1230, .32),
    ]) {
      s.frame(id, 1000 + t, t, shift: shift);
      recorder.observe(
        round: 1,
        sessionAlias: 1,
        tMs: t,
        eligibility: s.value,
        admission: id == 19
            ? GuidanceAdmission.evaluate(
                eligibility: s.value,
                currentFrame: null,
                evidence: s.latestValidity)
            : s.admission,
        validity: s.latestValidity,
        frame: s.latestFrame,
        geometry: _geometry(s.session, s.geometry),
      );
    }
    final records = recorder.export(includeRecords: true)['records'] as List;
    expect(records.first['changes'].last['contributionFrameIds'], [4, 7, 11]);
    expect(records.last['changes'].last['contributionFrameIds'], [15, 17, 19]);
    expect(records.last['changes'].first['types'],
        ['reconfirmed', 'candidateDenied']);
    expect(records.last['admission']['formalEnabled'], isFalse);
  });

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
    expect(
        defaultController
            .diagnostics(includeGuidanceEvidence: true)
            .containsKey('guidanceEvidence'),
        isFalse);
    defaultController.dispose();
    final trace = VisionTimeline(elapsed: () => elapsed);
    final v = VisionSessionController(elapsed: () => elapsed, timeline: trace);
    final debugFixture = (jsonDecode(
            File('test/fixtures/w06_0_debug_vision_results.json')
                .readAsStringSync()) as List)
        .first['debug'];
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
          'debug': debugFixture,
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
      final collected = jsonEncode(
          v.diagnostics(includeGuidanceEvidence: true)['guidanceEvidence']);
      expect(v.diagnostics()['guidanceEvidence'], isNot(contains('records')));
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
        expect(
            jsonEncode(v.diagnostics(
                includeGuidanceEvidence: true)['guidanceEvidence']),
            collected);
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
      final evidence = v.diagnostics(
          includeGuidanceEvidence: true)['guidanceEvidence'] as Map;
      final lastGroup = (evidence['records'] as List).last;
      final withdrawal = (lastGroup['related'] as List).last;
      expect(withdrawal['frameId'], isNull, reason: boundary);
      expect(withdrawal['frames'], isEmpty, reason: boundary);
      expect(lastGroup['frames'].first['pointSource'], 'nativeDebug');
      expect(withdrawal['source'], boundary == 'expiry' ? 'timer' : 'boundary');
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
        final savedEvidence = jsonEncode(
            v.diagnostics(includeGuidanceEvidence: true)['guidanceEvidence']);
        v.dispatch({...fullFrame(5, 2020, boundary), 'emittedAtMs': 2470});
        expect(v.result?.frameId, 4);
        expect(v.guidanceEligibility!.position.frames, 1);
        expect(
            jsonEncode(v.diagnostics(
                includeGuidanceEvidence: true)['guidanceEvidence']),
            savedEvidence);
      }
    }
    v.dispose();
  });
}
