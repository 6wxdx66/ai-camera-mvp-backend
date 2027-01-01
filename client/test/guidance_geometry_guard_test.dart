import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:photo_app/vision/guidance_admission.dart';
import 'package:photo_app/vision/guidance_eligibility.dart';
import 'package:photo_app/vision/vision_session_controller.dart';
import 'package:photo_app/vision/vision_timeline.dart';

const _standing = {
  'nose': (.50, .19),
  'leftShoulder': (.40, .32),
  'rightShoulder': (.60, .32),
  'leftElbow': (.35, .44),
  'rightElbow': (.65, .44),
  'leftWrist': (.34, .56),
  'rightWrist': (.66, .56),
  'leftHip': (.45, .54),
  'rightHip': (.55, .54),
  'leftKnee': (.44, .70),
  'rightKnee': (.56, .70),
  'leftAnkle': (.43, .87),
  'rightAnkle': (.57, .87),
};

Map<String, (double, double)> _placed(
    {double tilt = 0, double scale = 1, double shoulderX = .5}) {
  final theta = tilt * math.pi / 180;
  final cos = math.cos(theta);
  final sin = math.sin(theta);
  return _standing.map((name, point) {
    final x = (point.$1 - .5) * 480 * scale;
    final y = (point.$2 - .32) * 640 * scale;
    return MapEntry(name, (
      shoulderX + (x * cos - y * sin) / 480,
      .32 + (x * sin + y * cos) / 640
    ));
  });
}

class _Camera {
  _Camera({this.mirrored = true, this.landscape = false}) {
    trace = VisionTimeline(elapsed: () => elapsed);
    controller =
        VisionSessionController(timeline: trace, elapsed: () => elapsed);
    bind();
  }

  Duration elapsed = Duration.zero;
  final bool mirrored, landscape;
  late final VisionTimeline trace;
  late final VisionSessionController controller;
  int seq = 0;
  String session = 'synthetic';

  void bind() {
    controller.beginBinding();
    final fixture = jsonDecode(
            File('test/fixtures/w05_b1_native_events.json').readAsStringSync())
        as List;
    controller.dispatch(
        {...fixture[0] as Map, 'sessionId': session, 'eventSeq': ++seq});
    final (w, h) = landscape ? (640, 480) : (480, 640);
    controller.dispatch({
      ...fixture[1] as Map,
      'sessionId': session,
      'eventSeq': ++seq,
      'analysisSizePx': [640, 480],
      'analysisCropPx': [0, 0, 640, 480],
      'rotationDegrees': landscape ? 0 : 90,
      'previewSizePx': [w, h],
      'contentRectPx': [0, 0, w, h],
      'previewMirrored': mirrored,
      'lens': mirrored ? 'front' : 'back',
      'toPreviewPx': [mirrored ? -w : w, 0, mirrored ? w : 0, 0, h, 0, 0, 0, 1]
    });
    controller.confirmSession(session);
  }

  void frame(Map<String, (double, double)> pose, int t) {
    elapsed = Duration(milliseconds: t);
    controller.dispatch({
      'type': 'vision.result',
      'version': 1,
      'sessionId': session,
      'eventSeq': ++seq,
      'geometryId': 1,
      'frameId': seq,
      'frameReceivedAtMs': 1000 + t,
      'completedAtMs': 1030 + t,
      'emittedAtMs': 1040 + t,
      'inferenceMs': 30,
      'status': 'ok',
      'subjects': [
        if (pose.isNotEmpty)
          {
            'subjectId': 'person-1',
            'keypoints': [
              for (final point in pose.entries)
                {
                  'name': point.key,
                  'valid': true,
                  'x': point.value.$1,
                  'y': point.value.$2,
                  'confidence': .99
                }
            ],
          },
      ],
    });
  }
}

void main() {
  final suspect = _placed(tilt: 40, scale: .29, shoulderX: .90);
  final half = Map.of(_standing)
    ..removeWhere((name, _) => name.endsWith('Knee') || name.endsWith('Ankle'));
  final positive = {
    'standing': _standing,
    'arms raised': {
      ..._standing,
      'leftElbow': (.32, .22),
      'rightElbow': (.68, .22),
      'leftWrist': (.37, .09),
      'rightWrist': (.63, .09),
    },
    'slight side view': {
      for (final point in _standing.entries)
        point.key: (.5 + (point.value.$1 - .5) * .38, point.value.$2),
    },
    'seated': {
      ..._standing,
      'leftKnee': (.34, .56),
      'rightKnee': (.67, .58),
      'leftAnkle': (.34, .75),
      'rightAnkle': (.68, .75),
    },
    'distant': _placed(scale: .14),
    'crossed limbs': {
      ..._standing,
      'leftWrist': (.57, .46),
      'rightWrist': (.43, .46),
      'leftAnkle': (.55, .87),
      'rightAnkle': (.45, .87),
    },
    'near side': _placed(shoulderX: .88, scale: .58),
    'tilted': _placed(tilt: 40, scale: .54),
    'tilted near side': _placed(tilt: 40, scale: .6, shoulderX: .88),
  };
  testWidgets('one geometric signal or a pair does not veto a normal pose',
      (tester) async {
    for (final entry in positive.entries) {
      final camera = _Camera();
      camera.frame(entry.value, 0);
      camera.frame(entry.value, 160);
      camera.frame(entry.value, 320);
      expect(camera.controller.guidanceAdmission.wouldAdmitPosition, isTrue,
          reason: entry.key);
      expect(camera.controller.guidanceAdmission.wouldAdmitFullBody, isTrue,
          reason: entry.key);
      camera.controller.dispose();
    }
    final camera = _Camera();
    final legs = Map.of(_standing)
      ..removeWhere((name, _) => !RegExp(r'Hip|Knee|Ankle').hasMatch(name));
    for (final (pose, start) in [(half, 0), (legs, 480)]) {
      for (var i = 0; i < 3; i++) {
        camera.frame(pose, start + 160 * i);
      }
      expect(camera.controller.guidanceAdmission.wouldAdmitPosition,
          identical(pose, half));
      expect(camera.controller.guidanceAdmission.wouldAdmitFullBody, isFalse);
    }
    camera.controller.dispose();
  });

  testWidgets(
      'compact diagonal side pose is denied even after W05 confirmation',
      (tester) async {
    for (final pose in [
      suspect,
      suspect.map((name, point) => MapEntry(name, (1 - point.$1, point.$2))),
    ]) {
      final camera = _Camera();
      final v = camera.controller;
      for (final t in [0, 147, 279]) {
        camera.frame(pose, t);
      }
      expect(v.guidanceEligibility!.position.state, GuidanceState.confirmed);
      expect(v.guidanceEligibility!.fullBody.state, GuidanceState.pending);
      expect(v.guidanceAdmission.position.reason,
          GuidanceAdmissionReason.compactTiltedSidePose);
      expect(v.guidanceAdmission.position.previousWouldAdmit, isTrue);
      camera.frame(pose, 420);
      expect(v.guidanceEligibility!.fullBody.state, GuidanceState.confirmed);
      expect(v.guidanceAdmission.fullBody.reason,
          GuidanceAdmissionReason.compactTiltedSidePose);
      expect(v.guidanceAdmission.fullBody.previousWouldAdmit, isTrue);
      expect(v.guidanceAdmission.fullBodyEnabled, isFalse);
      final distance = v.currentDistanceMeasurement!;
      expect(distance.measurement.c.ratio, isNotNull);
      expect(distance.candidateState, GuidanceState.confirmed);
      expect(distance.wouldAdmit, isFalse);
      expect(distance.admissionReason,
          GuidanceAdmissionReason.compactTiltedSidePose);
      final snapshot = v.diagnostics(includeGuidanceEvidence: true);
      final records = (snapshot['guidanceEvidence'] as Map)['records'] as List;
      final admission = records.last['admission'];
      expect(admission['ruleVersion'], 'W06.0-3');
      expect(admission['fullBody']['reason'], 'compactTiltedSidePose');
      expect(admission['geometry']['torsoTiltDegrees'], closeTo(40, .01));
      camera.frame({}, 580);
      expect(v.guidanceAdmission.wouldAdmitPosition, isFalse);
      expect(v.guidanceEligibility!.position.reason, GuidanceReason.noSubject);
      v.dispose();
    }
  });

  testWidgets(
      'a clean suffix restores each capability using its existing window',
      (tester) async {
    final camera = _Camera();
    final v = camera.controller;
    final clean = _placed(tilt: 32, scale: .29, shoulderX: .90);
    for (final t in [0, 147, 279, 420]) {
      camera.frame(suspect, t);
    }
    camera.frame(clean, 560);
    expect(v.guidanceEligibility!.position.state, GuidanceState.confirmed);
    expect(v.guidanceAdmission.position.reason,
        GuidanceAdmissionReason.awaitingCleanConfirmation);
    expect(v.currentDistanceMeasurement!.admissionReason,
        GuidanceAdmissionReason.awaitingCleanConfirmation);
    camera.frame(suspect, 690);
    expect(v.guidanceAdmission.position.reason,
        GuidanceAdmissionReason.compactTiltedSidePose);
    camera.frame(clean, 830);
    camera.frame(clean, 970);
    expect(v.guidanceAdmission.wouldAdmitPosition, isFalse);
    camera.frame(clean, 1110);
    expect(v.guidanceAdmission.wouldAdmitPosition, isTrue);
    expect(v.guidanceAdmission.wouldAdmitFullBody, isFalse);
    camera.frame(clean, 1250);
    expect(v.guidanceAdmission.wouldAdmitFullBody, isTrue);
    expect(v.currentDistanceMeasurement!.wouldAdmit, isTrue);
    camera.frame(
        Map.of(clean)
          ..removeWhere(
              (name, _) => name.endsWith('Knee') || name.endsWith('Ankle')),
        1390);
    expect(v.guidanceAdmission.wouldAdmitPosition, isTrue);
    expect(v.guidanceAdmission.wouldAdmitFullBody, isFalse);
    camera.elapsed = const Duration(milliseconds: 1800);
    expect(v.guidanceAdmission.wouldAdmitPosition, isFalse);
    v.stop(reason: 'lensSwitch');
    camera.session = 'new-session';
    camera.bind();
    for (final t in [1900, 2060, 2220]) {
      camera.frame(_standing, t);
    }
    expect(v.guidanceAdmission.wouldAdmitFullBody, isTrue);
    expect(v.guidanceAdmission.positionEnabled, isFalse);
    v.dispose();
  });

  const inwardFace = {
    'nose': (.52, .40),
    'leftEye': (.49, .37),
    'rightEye': (.53, .37),
  };
  final local = {..._standing, ...inwardFace};
  testWidgets('face consensus vetoes full body without interrupting position',
      (tester) async {
    for (final camera in [
      _Camera(),
      _Camera(mirrored: false),
      _Camera(landscape: true, mirrored: false),
    ]) {
      final v = camera.controller;
      for (final t in [0, 160, 320]) {
        camera.frame(_standing, t);
      }
      expect(v.guidanceAdmission.wouldAdmitFullBody, isTrue);
      for (final t in [480, 640]) {
        camera.frame(local, t);
        expect(v.guidanceEligibility!.fullBody.state, GuidanceState.confirmed);
        expect(v.guidanceAdmission.wouldAdmitPosition, isTrue);
        expect(v.guidanceAdmission.fullBody.reason,
            GuidanceAdmissionReason.faceInTorsoBand);
        final distance = v.currentDistanceMeasurement!;
        expect(distance.measurement.c.ratio, isNotNull);
        expect(
            distance.admissionReason, GuidanceAdmissionReason.faceInTorsoBand);
        expect(distance.wouldAdmit, isFalse);
      }
      camera.frame(_standing, 800);
      expect(v.guidanceAdmission.fullBody.reason,
          GuidanceAdmissionReason.awaitingCleanConfirmation);
      camera.frame(local, 960);
      for (final t in [1120, 1260, 1400]) {
        camera.frame(_standing, t);
        expect(v.guidanceAdmission.wouldAdmitPosition, isTrue);
        expect(v.guidanceAdmission.wouldAdmitFullBody, isFalse);
      }
      camera.frame(_standing, 1540);
      expect(v.guidanceAdmission.wouldAdmitFullBody, isTrue);
      final data = v.diagnostics(includeGuidanceEvidence: true);
      final encoded = jsonEncode(data);
      expect(encoded, contains('faceInTorsoBand'));
      expect(encoded, contains('awaitingCleanConfirmation'));
      expect(encoded, contains('faceProjections'));
      expect(encoded, contains('hipToAnkleSignedVertical'));
      expect(v.guidanceAdmission.fullBodyEnabled, isFalse);
      v.dispose();
    }
  });

  testWidgets('bilateral inversion vetoes both and allows separate recovery',
      (tester) async {
    final camera = _Camera();
    final v = camera.controller;
    final inverted = _placed(tilt: 125, scale: .49);
    for (final t in [0, 160, 320]) {
      camera.frame(inverted, t);
    }
    expect(v.guidanceEligibility!.position.state, GuidanceState.confirmed);
    expect(v.guidanceEligibility!.fullBody.state, GuidanceState.confirmed);
    expect(v.guidanceAdmission.position.reason,
        GuidanceAdmissionReason.invertedTorsoAndLegs);
    expect(v.guidanceAdmission.fullBody.reason,
        GuidanceAdmissionReason.invertedTorsoAndLegs);
    expect(v.currentDistanceMeasurement!.admissionReason,
        GuidanceAdmissionReason.invertedTorsoAndLegs);
    expect(v.currentDistanceMeasurement!.wouldAdmit, isFalse);
    camera.frame(local, 480);
    camera.frame(local, 620);
    expect(v.guidanceAdmission.wouldAdmitPosition, isFalse);
    camera.frame(local, 760);
    expect(v.guidanceAdmission.wouldAdmitPosition, isTrue);
    expect(v.guidanceEligibility!.fullBody.state, GuidanceState.pending);
    camera.frame(local, 800);
    expect(v.guidanceAdmission.fullBody.reason,
        GuidanceAdmissionReason.faceInTorsoBand);
    for (final t in [900, 1040, 1180]) {
      camera.frame(_standing, t);
      expect(v.guidanceAdmission.wouldAdmitPosition, isTrue);
      expect(v.guidanceAdmission.wouldAdmitFullBody, isFalse);
    }
    camera.frame(_standing, 1320);
    expect(v.guidanceAdmission.wouldAdmitFullBody, isTrue);
    camera.frame(inverted, 1480);
    camera.frame({}, 1640);
    expect(v.guidanceEligibility!.position.reason, GuidanceReason.noSubject);
    v.stop(reason: 'lensSwitch');
    camera.session = 'new-scope';
    camera.bind();
    for (final t in [1800, 1960, 2120]) {
      camera.frame(_standing, t);
    }
    expect(v.guidanceAdmission.wouldAdmitFullBody, isTrue);
    v.dispose();
  });

  testWidgets('low head, bent torso and missing points keep their W05 support',
      (tester) async {
    final leaning = _placed(tilt: 50, scale: .69);
    final shoulder = (
      (leaning['leftShoulder']!.$1 + leaning['rightShoulder']!.$1) / 2,
      (leaning['leftShoulder']!.$2 + leaning['rightShoulder']!.$2) / 2,
    );
    final hip = (
      (leaning['leftHip']!.$1 + leaning['rightHip']!.$1) / 2,
      (leaning['leftHip']!.$2 + leaning['rightHip']!.$2) / 2,
    );
    final cases = [
      {
        ..._standing,
        'nose': (.50, .34),
        'leftEye': (.48, .313),
        'rightEye': (.52, .313)
      },
      {
        ...leaning,
        for (final name in ['nose', 'leftEye', 'rightEye'])
          name: ((shoulder.$1 + hip.$1) / 2, (shoulder.$2 + hip.$2) / 2)
      },
      Map.of(_standing)..remove('nose'),
      Map.of(_standing)..remove('rightHip'),
    ];
    for (final (index, pose) in cases.indexed) {
      final camera = _Camera();
      for (final t in [0, 160, 320]) {
        camera.frame(pose, t);
      }
      expect(camera.controller.guidanceAdmission.wouldAdmitPosition, isTrue);
      expect(
          camera.controller.guidanceAdmission.wouldAdmitFullBody, index != 2);
      camera.controller.dispose();
    }
  });
}
