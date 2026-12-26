import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:photo_app/vision/vision_event.dart';
import 'package:photo_app/vision/vision_pose_stabilizer.dart';

VisionResultEvent pose(int ms, double wrist,
    {String session = 'rear-4:3',
    int geometry = 1,
    double shift = 0,
    double scale = .4,
    bool missing = false,
    bool empty = false,
    bool multiple = false}) {
  VisionKeypoint point(String name, double x, double y) => VisionKeypoint(
      name: name, valid: true, position: VisionPoint(x + shift, y));
  final person = VisionSubject(
      subjectId: 'frame-local',
      boxSource: VisionBoxSource.poseDerived,
      box: VisionRect(.3 + shift, .25, .3 + shift + scale, .8),
      keypoints: [
        point('leftShoulder', .4, .4),
        point('rightShoulder', .6, .4),
        point('leftHip', .4, .7),
        point('rightHip', .6, .7),
        if (missing)
          const VisionKeypoint(name: 'leftWrist', valid: false)
        else
          point('leftWrist', wrist, .6),
      ]);
  return VisionResultEvent(
      VisionEventHeader(
          version: 1, sessionId: session, eventSeq: ms, emittedAtMs: ms),
      geometryId: geometry,
      frameId: ms,
      frameReceivedAtMs: ms,
      completedAtMs: ms,
      status: empty ? VisionResultStatus.ok : VisionResultStatus.partial,
      subjects: empty
          ? []
          : [
              person,
              if (multiple) VisionSubject(subjectId: 'other', keypoints: [])
            ]);
}

double shown(VisionPoseStabilizer filter, VisionResultEvent event,
    {bool enabled = true}) {
  filter.update(event, enabled: enabled);
  return filter.displayFor(event)!.points['leftWrist']!.x;
}

void main() {
  test('stationary samples have no drift and alternating noise is reduced', () {
    final still = VisionPoseStabilizer();
    for (var i = 0; i < 10; i++) {
      expect(shown(still, pose(170 * i, .5)), .5);
    }
    final raw = [.500, .508, .492, .508, .492, .508, .492, .508, .492];
    final filter = VisionPoseStabilizer();
    final stable = [
      for (var i = 0; i < raw.length; i++) shown(filter, pose(170 * i, raw[i]))
    ];
    double rms(List<double> xs) => math.sqrt(
        xs.map((x) => math.pow(x - .5, 2)).reduce((a, b) => a + b) / xs.length);
    expect(rms(stable), lessThan(rms(raw) * .65));
    // Published measurements come directly from this deterministic test.
    // ignore: avoid_print
    print('synthetic jitter RMS: raw=${rms(raw)} stabilized=${rms(stable)}');
  });

  test(
      'uniform motion has bounded lag and faster points follow the current sample',
      () {
    final filter = VisionPoseStabilizer();
    final slowErrors = [
      for (var i = 0; i < 7; i++)
        (shown(filter, pose(170 * i, .4 + i * .02)) - (.4 + i * .02)).abs()
    ];
    expect(slowErrors.reduce(math.max), lessThan(.025));
    final fastError = (shown(filter, pose(7 * 170, .68)) - .68).abs();
    expect(fastError, 0);
    // ignore: avoid_print
    print(
        'synthetic motion: max slow error=${slowErrors.reduce(math.max)} fast error=$fastError');
    final step = pose(8 * 170, .48, shift: .24);
    expect(shown(filter, step), .72);
    expect(filter.resetReason, 'subjectMoved');
  });

  test(
      'frame spacing changes EMA weight and invalid time or long absence resets',
      () {
    final quick = VisionPoseStabilizer(), slower = VisionPoseStabilizer();
    shown(quick, pose(0, .5));
    shown(slower, pose(0, .5));
    expect(shown(quick, pose(100, .505)),
        lessThan(shown(slower, pose(260, .505))));
    expect(shown(quick, pose(100, .515)), .515);
    expect(quick.resetReason, 'nonIncreasingTime');
    expect(shown(quick, pose(90, .52)), .52);
    expect(quick.resetReason, 'nonIncreasingTime');
    expect(shown(quick, pose(500, .525)), .525);
    expect(quick.resetReason, 'sampleGap');
    quick.update(null, enabled: true, clearReason: 'expired');
    expect(quick.resetReason, 'expired');
    expect(shown(quick, pose(550, .53)), .53);
  });

  test(
      'invalid and reappearing joints and an empty result clear the relevant history',
      () {
    final filter = VisionPoseStabilizer();
    shown(filter, pose(0, .5));
    final missing = pose(170, .5, missing: true);
    filter.update(missing, enabled: true);
    expect(filter.displayFor(missing)!.points, isNot(contains('leftWrist')));
    expect(filter.resetReason, 'pointLost');
    expect(shown(filter, pose(340, .51)), .51);
    final noPerson = pose(510, .51, empty: true);
    filter.update(noPerson, enabled: true);
    expect(filter.displayFor(noPerson), isNull);
    expect(filter.resetReason, 'noPerson');
    expect(shown(filter, pose(680, .52)), .52);
    final multiple = pose(850, .52, multiple: true);
    filter.update(multiple, enabled: true);
    expect(filter.displayFor(multiple), isNull);
  });

  test('a lens, aspect, geometry or subject-scale change starts from raw', () {
    final filter = VisionPoseStabilizer();
    shown(filter, pose(0, .5));
    expect(shown(filter, pose(170, .53, session: 'front-4:3')), .53);
    expect(filter.resetReason, 'sessionChanged');
    expect(shown(filter, pose(340, .54, session: 'front-16:9')), .54);
    expect(filter.resetReason, 'sessionChanged');
    expect(
        shown(filter, pose(510, .55, session: 'front-16:9', geometry: 2)), .55);
    expect(filter.resetReason, 'geometryChanged');
    expect(
        shown(filter,
            pose(680, .56, session: 'front-16:9', geometry: 2, scale: .2)),
        .56);
    expect(filter.resetReason, 'subjectScaleChanged');
  });

  test('mode switch resets history and raw data survives aligned pose bounds',
      () {
    final filter = VisionPoseStabilizer();
    shown(filter, pose(0, .60));
    final raw = pose(170, .61);
    expect(shown(filter, raw), lessThan(.61));
    final display = filter.displayFor(raw)!;
    expect(display.raw, same(raw));
    expect(raw.subjects!.single.keypoints.last.position!.x, .61);
    expect(display.box!.right,
        closeTo(display.points['leftWrist']!.x + .04, 1e-9));
    final diagnostics = filter.diagnostics(raw);
    expect(diagnostics['mode'], 'stabilized');
    expect(diagnostics['rawBox'], [.3, .25, .7, .8]);
    expect(diagnostics['stableDisplayBox'], isNot(diagnostics['rawBox']));
    filter.update(raw, enabled: false);
    expect(filter.displayFor(raw), isNull);
    expect(shown(filter, raw), .61);
    expect(filter.resetReason, 'modeChanged');
  });
}
