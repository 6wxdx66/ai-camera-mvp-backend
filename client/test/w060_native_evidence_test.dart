import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_app/vision/vision_diagnostic_export.dart';
import 'package:photo_app/vision/vision_event.dart';
import 'package:photo_app/vision/vision_event_parser.dart';
import 'package:photo_app/vision/vision_session_controller.dart';
import 'package:photo_app/vision/vision_timeline.dart';

List<Map<String, dynamic>> _fixture(String name) =>
    (jsonDecode(File('test/fixtures/$name.json').readAsStringSync()) as List)
        .cast<Map<String, dynamic>>();

VisionResultEvent _parse(Object? wire) =>
    (parseVisionEvent(wire) as VisionParsed).event as VisionResultEvent;

void main() {
  final fixtures = _fixture('w06_0_debug_vision_results');
  final partial = fixtures.first;
  final empty = fixtures.last;
  final rows =
      (partial['debug']['points'] as List).cast<Map<String, dynamic>>();
  final v1 = _fixture('w05_b1_native_events');

  test('B Debug fixtures preserve all anatomical points and native states', () {
    final result = _parse(partial);
    final debug = result.debugPoints!;
    final points = {for (final point in debug.points) point.name: point};
    expect(points.keys.toSet(), VisionDebugPoints.names);
    expect(debug.issues, isEmpty);
    expect(points['nose']!.valid, isTrue);
    expect(points['nose']!.inFrameLikelihood, .97);
    expect(points['leftEar']!.pointState, VisionDebugPointState.belowThreshold);
    expect(points['leftEar']!.valid, isFalse);
    expect(points['leftEar']!.position!.x, .5);
    expect(points['leftEar']!.inFrameLikelihood, .31);
    expect(points['rightEar']!.pointState, VisionDebugPointState.missing);
    expect(points['rightEar']!.position, isNull);
    expect(points['rightEar']!.inFrameLikelihood, isNull);
    expect(
        points['leftWrist']!.pointState, VisionDebugPointState.invalidPosition);
    expect(points['leftWrist']!.position, isNull);
    expect(points['leftWrist']!.inFrameLikelihood, .8);
    expect(points['rightWrist']!.position!.x, 1.12);
    final business = result.subjects!.single.keypoints;
    expect(business.firstWhere((point) => point.name == 'leftEar').position,
        isNull);
    expect(() => debug.points.clear(), throwsUnsupportedError);

    final noPerson = _parse(empty);
    expect(noPerson.subjects, isEmpty);
    expect(noPerson.debugPoints!.points, hasLength(17));
    expect(noPerson.debugPoints!.issues, isEmpty);
    expect(
        noPerson.debugPoints!.points.every((point) =>
            !point.valid &&
            point.inFrameLikelihood! < .5 &&
            point.pointState == VisionDebugPointState.belowThreshold),
        isTrue);
    expect(_parse(Map.of(partial)..remove('debug')).debugPoints, isNull);
    expect(
        ((parseVisionEvent(partial, includeDebugPoints: false) as VisionParsed)
                .event as VisionResultEvent)
            .debugPoints,
        isNull);
  });

  test('bad Debug rows degrade independently of strict business v1', () {
    final altered = [
      for (final row in rows)
        switch (row['name']) {
          'nose' => {...row, 'inFrameLikelihood': 1, 'x': -.15},
          'leftEar' => {...row, 'inFrameLikelihood': 0},
          'rightWrist' => {...row, 'x': double.nan, 'inFrameLikelihood': 1.1},
          'leftWrist' => {...row, 'valid': 'false'},
          'leftElbow' => {...row, 'pointState': 'futureState'},
          'rightEar' => {...row, 'name': 'nose'},
          'rightElbow' => {...row, 'name': 'unexpectedPoint'},
          'leftEye' => Map.of(row)..remove('name'),
          'rightEye' => Map.of(row)..remove('inFrameLikelihood'),
          _ => row,
        },
    ];
    final result = _parse({
      ...partial,
      'debug': {'points': altered}
    });
    expect(result.status, VisionResultStatus.partial);
    expect(
        result.subjects!.single.keypoints.where((p) => p.valid), hasLength(2));
    final debug = result.debugPoints!;
    final points = {for (final point in debug.points) point.name: point};
    expect(points.keys, isNot(contains('nose')));
    expect(points['leftEar']!.inFrameLikelihood, 0);
    expect(points['rightWrist']!.position, isNull);
    expect(points['rightWrist']!.inFrameLikelihood, isNull);
    expect(points['rightEye']!.inFrameLikelihood, isNull);
    expect(
        debug.issues,
        containsAll([
          VisionDebugIssue.duplicateName,
          VisionDebugIssue.unknownName,
          VisionDebugIssue.invalidPoint,
          VisionDebugIssue.invalidCoordinates,
          VisionDebugIssue.invalidLikelihood,
          VisionDebugIssue.missingPoints,
          VisionDebugIssue.missingFields,
        ]));
    final edge = _parse({
      ...partial,
      'debug': {
        'points': [altered.first]
      }
    }).debugPoints!.points.single;
    expect(edge.inFrameLikelihood, 1);
    expect(edge.position!.x, -.15);
    for (final (payload, issue) in [
      ('bad', VisionDebugIssue.malformedPayload),
      ({'points': 17}, VisionDebugIssue.malformedPayload),
      (
        {
          'points': [...rows, rows.first]
        },
        VisionDebugIssue.tooManyPoints
      ),
    ]) {
      final debug = _parse({...empty, 'debug': payload}).debugPoints!;
      expect(debug.points, isEmpty);
      expect(debug.issues, {issue});
    }
    final mismatchedBusiness = {
      ...empty,
      'subjects': [
        {
          'subjectId': 'synthetic',
          'keypoints': [rows.firstWhere((p) => p['name'] == 'leftEar')],
        }
      ],
    };
    expect(parseVisionEvent(mismatchedBusiness), isA<VisionMalformed>());
  });

  testWidgets('same-frame snapshots survive rebind and async document save',
      (tester) async {
    var elapsed = Duration.zero;
    final trace = VisionTimeline(elapsed: () => elapsed);
    final controller =
        VisionSessionController(timeline: trace, elapsed: () => elapsed);
    final control =
        VisionSessionController(trackGuidance: true, elapsed: () => elapsed);
    addTearDown(controller.dispose);
    addTearDown(control.dispose);
    const session = 'synthetic-private-session';
    for (final camera in [controller, control]) {
      camera.beginBinding();
      camera.dispatch({...v1[0], 'sessionId': session});
      camera.dispatch({...v1[1], 'sessionId': session});
      camera.confirmSession(session);
    }

    void publish(int frame, int tMs, Map<String, dynamic> wire) {
      elapsed = Duration(milliseconds: tMs);
      final event = {
        ...wire,
        'sessionId': session,
        'eventSeq': frame + 2,
        'frameId': frame,
        'frameReceivedAtMs': 1000 + tMs,
        'completedAtMs': 1030 + tMs,
        'emittedAtMs': 1040 + tMs,
      };
      controller.dispatch(event);
      control.dispatch(event);
      expect(control.result?.debugPoints, isNull);
      expect(controller.phase, control.phase);
      expect(controller.poseValidity.toJson(), control.poseValidity.toJson());
      expect(controller.guidanceEligibility!.toJson(),
          control.guidanceEligibility!.toJson());
      expect(controller.guidanceAdmission.toJson(),
          control.guidanceAdmission.toJson());
    }

    final pose = <String, (double, double)>{
      'nose': (.5, .22),
      'leftEye': (.48, .21),
      'rightEye': (.52, .21),
      'leftEar': (.46, .23),
      'rightEar': (.54, .23),
      'leftShoulder': (.40, .32),
      'rightShoulder': (.60, .32),
      'leftElbow': (.37, .43),
      'rightElbow': (.63, .43),
      'leftWrist': (.37, .56),
      'rightWrist': (.63, .56),
      'leftHip': (.45, .54),
      'rightHip': (.55, .54),
      'leftKnee': (.44, .70),
      'rightKnee': (.56, .70),
      'leftAnkle': (.43, .87),
      'rightAnkle': (.57, .87),
    };
    Map<String, dynamic> full(double likelihood) {
      final business = [
        for (final point in pose.entries)
          {
            'name': point.key,
            'valid': true,
            'x': point.value.$1,
            'y': point.value.$2
          },
      ];
      return {
        ...empty,
        'subjects': [
          {'subjectId': 'synthetic', 'keypoints': business}
        ],
        'debug': {
          'points': [
            for (final point in business)
              {
                ...point,
                'inFrameLikelihood': likelihood,
                'pointState': 'valid'
              },
          ]
        },
      };
    }

    publish(1, 0, partial);
    for (var round = 0; round < 14; round++) {
      final start = 160 + round * 640;
      final frame = 10 + round * 10;
      publish(frame, start, full(.91));
      publish(frame + 2, start + 160, full(.92));
      publish(frame + 6, start + 320, full(.93));
      expect(controller.guidanceAdmission.wouldAdmitFullBody, isTrue);
      expect(controller.guidanceAdmission.fullBodyEnabled, isFalse);
      publish(frame + 7, start + 480, empty);
      expect(controller.phase, VisionResultPhase.noPerson);
      expect(controller.guidanceAdmission.wouldAdmitPosition, isFalse);
      expect(controller.guidanceAdmission.wouldAdmitFullBody, isFalse);
    }
    for (var i = 0; i < 240; i++) {
      trace.note(i < 192 ? 'geometry' : 'result', 'synthetic',
          result: controller.result, geometry: controller.geometry);
    }
    final snapshot = controller.diagnostics(includeGuidanceEvidence: true);
    final summary = controller.diagnostics();
    expect(jsonEncode(summary), isNot(contains('inFrameLikelihood')));
    expect(summary['guidanceEvidence'], isNot(contains('records')));
    final evidence = snapshot['guidanceEvidence'] as Map;
    expect(evidence['retained'], 12);
    expect(evidence['overwritten'], 2);
    expect((snapshot['timeline'] as Map)['events'], hasLength(240));
    expect((snapshot['timeline'] as Map)['critical']['events'], hasLength(192));
    final last = (evidence['records'] as List).last;
    expect(last['changes'].last['contributionFrameIds'], [140, 142, 146]);
    final frames = {
      for (final frame in last['frames']) frame['frameId']: frame
    };
    for (final (id, expected) in [(140, .91), (142, .92), (146, .93)]) {
      expect(frames[id]['pointSource'], 'nativeDebug');
      expect(frames[id]['nativeDebugPointCount'], 17);
      expect(frames[id]['keypoints'].first['inFrameLikelihood'], expected);
    }
    for (final withdrawal in last['related']) {
      final frame = withdrawal['frames'].single;
      expect(frame['frameId'], 147);
      expect(frame['poseValidity']['state'], 'noSubject');
      expect(frame['keypoints'], hasLength(17));
      expect(
          frame['keypoints'].every((Map point) =>
              point['pointState'] == 'belowThreshold' &&
              (point['inFrameLikelihood'] as num) < .5),
          isTrue);
    }

    final picker = Completer<void>();
    const channel = MethodChannel('guangji/debug_vision_document');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    final saved = Completer<List<int>>();
    addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
    messenger.setMockMethodCallHandler(channel, (call) async {
      await picker.future;
      saved.complete((call.arguments as Map)['bytes'] as List<int>);
      return 'saved';
    });
    final export = VisionDiagnosticExporter(channel: channel).save(snapshot);
    controller.stop(reason: 'background');
    trace.reset();
    expect(
        controller.diagnostics(
            includeGuidanceEvidence: true)['guidanceEvidence'],
        containsPair('retained', 0));
    picker.complete();
    await tester.pump();
    expect(await export, VisionDocumentOutcome.saved);
    final bytes = await saved.future;
    final document = jsonDecode(utf8.decode(bytes));
    expect(document['guidanceEvidence'], evidence);
    expect(utf8.decode(bytes), isNot(contains(session)));
    stdout.writeln('W06.0-C synthetic payload: '
        '${utf8.encode(jsonEncode(evidence)).length} evidence bytes, '
        '${bytes.length} document bytes');
    controller.stop();
    control.stop();
  });
}
