import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:photo_app/vision/pose_validity.dart';
import 'package:photo_app/vision/vision_event.dart';
import 'package:photo_app/vision/vision_session_controller.dart';
import 'package:photo_app/vision/vision_timeline.dart';

void main() {
  testWidgets(
      'slow frames retain true age and never extend the active result timer',
      (tester) async {
    final origin = tester.binding.clock.now();
    final v = VisionSessionController(
        elapsed: () => tester.binding.clock.now().difference(origin));
    final events = jsonDecode(
            File('test/fixtures/w05_b1_native_events.json').readAsStringSync())
        as List;
    v.beginBinding();
    v.dispatch(events[0]);
    v.dispatch(events[1]);
    v.confirmSession((events[0] as Map)['sessionId']);
    var frame = 0;
    for (final age in [60, 150, 300, 450, 700]) {
      frame++;
      final receipt = frame * 150;
      v.dispatch({
        ...events[4] as Map,
        'frameId': frame,
        'eventSeq': frame + 2,
        'frameReceivedAtMs': receipt,
        'completedAtMs': receipt + age,
        'emittedAtMs': receipt + age,
        'inferenceMs': age,
        'performance': {
          'preprocessMs': 10,
          'pendingWaitMs': 5,
          'ageAtInferenceStartMs': 15,
          'privatePath': '/ignored'
        }
      });
      if (age < 450) {
        expect(v.result?.frameId, frame);
      }
    }
    final diagnostic = v.diagnostics();
    expect(diagnostic['nativeReceiveToEmitWindowMs'],
        {'sampleCount': 5, 'p50': 300, 'p90': 700, 'p95': 700, 'max': 700});
    final latest = diagnostic['latestPerformance'] as Map;
    expect(latest['ageAtFlutterValidationMs'], 700);
    expect(latest['performance'],
        {'preprocessMs': 10, 'pendingWaitMs': 5, 'ageAtInferenceStartMs': 15});
    expect((diagnostic['counts'] as Map)['expiredOnArrival'], 2);
    expect(v.result?.frameId, 3);
    await tester.pump(const Duration(milliseconds: 149));
    expect(v.result?.frameId, 3);
    await tester.pump(const Duration(milliseconds: 1));
    expect(v.result, isNull);
    expect((v.diagnostics()['counts'] as Map)['expiredByTimer'], 1);
    v.dispose();
  });
  final wire = jsonDecode(
          File('test/fixtures/w05_b1_native_events.json').readAsStringSync())
      as List;
  Map<String, Object?> event(
    int index,
    int seq, {
    String session = 'active',
    int? geometry,
    int? frame,
  }) =>
      {
        ...Map<String, Object?>.from(wire[index] as Map),
        'sessionId': session,
        'eventSeq': seq,
        if (geometry != null) 'geometryId': geometry,
        if (frame != null) 'frameId': frame,
      };

  void bind(VisionSessionController v) {
    v.beginBinding();
    v.dispatch(event(0, 1));
    v.dispatch(event(1, 2));
    v.confirmSession('active');
  }

  testWidgets('guidance deadline also applies before the painter timer runs',
      (tester) async {
    var elapsed = Duration.zero;
    final v = VisionSessionController(elapsed: () => elapsed);
    bind(v);
    v.dispatch(event(4, 3));
    expect(v.result, isNotNull);
    expect(v.poseValidity.reasons,
        isNot(contains(PoseValidityReason.staleResult)));
    elapsed = const Duration(milliseconds: 450);
    expect(v.result, isNotNull);
    expect(v.poseValidity.reasons, {PoseValidityReason.staleResult});
    expect(v.poseValidity.canGuidePosition, false);
    v.dispose();
  });

  testWidgets('timeline separates rejects, real clears and expiry',
      (tester) async {
    final origin = tester.binding.clock.now();
    Duration elapsed() => tester.binding.clock.now().difference(origin);
    final trace = VisionTimeline(elapsed: elapsed);
    final v = VisionSessionController(elapsed: elapsed, timeline: trace);
    bind(v);
    v.dispatch(event(11, 3, geometry: 1, frame: 10));
    await tester.pump(const Duration(milliseconds: 100));
    v.dispatch(event(4, 4, frame: 11));
    v.dispatch(event(4, 4, frame: 11));
    v.dispatch(event(4, 5, frame: 10));
    v.dispatch(event(4, 6, frame: 12, geometry: 0));
    v.dispatch(event(4, 6, frame: 12, session: 'private-id'));
    v.dispatch({
      ...event(4, 7, frame: 12),
      'frameReceivedAtMs': 0,
      'completedAtMs': 500,
      'emittedAtMs': 500,
      'performance': {'preprocessMs': 17, 'privatePath': 'test-private-path'}
    });
    expect(v.result?.frameId, 11);
    await tester.pump(const Duration(milliseconds: 350));
    expect(v.result?.frameId, 11);
    await tester.pump(const Duration(milliseconds: 50));
    expect(v.result, isNull);
    v.dispatch(event(11, 8, geometry: 1, frame: 13));
    v.dispatch(event(2, 9, frame: 14));
    v.dispatch(event(6, 10, frame: 15));
    final json = trace.export();
    final events = (json['events'] as List).cast<Map>();
    expect(
        events
            .where((e) => e['eventType'] == 'discard')
            .map((e) => e['reason']),
        [
          'eventSequence',
          'frameOrder',
          'oldGeometry',
          'oldSession',
          'expiredOnArrival'
        ]);
    final expired = events.firstWhere((e) => e['reason'] == 'expiredOnArrival');
    expect(expired['currentResultRetained'], true);
    expect(expired['preprocessMs'], 17);
    expect(expired['knownAgeMs'], 500);
    final counts = json['counts'] as Map;
    for (final key in [
      'result.person',
      'result.partial',
      'result.noPerson',
      'result.inferenceFailed',
      'resultCleared.noPerson',
      'resultCleared.timer'
    ]) {
      expect(counts[key], isPositive, reason: key);
    }
    final encoded = jsonEncode(json);
    for (final secret in [
      'private-id',
      'test-private-path',
      'keypoints',
      'leftShoulder'
    ]) {
      expect(encoded, isNot(contains(secret)));
    }
    trace.reset();
    expect(v.sessionId, 'active');
    expect((trace.export()['events'] as List).length, 1);
    v.dispose();
  });

  testWidgets(
      'early startup, first success without person, partial and timed expiry',
      (tester) async {
    final origin = tester.binding.clock.now();
    final v = VisionSessionController(
        elapsed: () => tester.binding.clock.now().difference(origin));
    v.beginBinding();
    v.dispatch(event(8, 1));
    v.confirmSession('active');
    expect(v.model, VisionState.loading);
    v.dispatch(event(0, 2));
    expect(v.model, VisionState.ready);
    expect(v.firstInferenceSucceeded, isFalse);
    expect(v.geometry, isNull);
    v.dispatch(event(1, 3));
    v.dispatch(event(2, 4, frame: 101));
    expect(v.firstInferenceSucceeded, isTrue);
    expect(v.phase, VisionResultPhase.noPerson);
    expect(v.personCount, 0);
    await tester.pump(const Duration(milliseconds: 150));
    v.dispatch(event(11, 5, geometry: 1, frame: 104));
    expect(v.phase, VisionResultPhase.person);
    expect(v.personCount, 1);
    expect(v.validPointCount, 17);
    expect(v.receivedHz, closeTo(1000 / 150, .001));
    v.dispatch(event(4, 6, frame: 109));
    expect(v.phase, VisionResultPhase.partial);
    expect(v.validPointCount, 2);
    v.dispatch(event(5, 7, frame: 111));
    expect(v.result?.frameId, 109);
    await tester.pump(const Duration(milliseconds: 399));
    expect(v.personCount, 1);
    await tester.pump(const Duration(milliseconds: 1));
    expect(v.phase, VisionResultPhase.expired);
    expect(v.personCount, isNull);
    expect(v.diagnostics()['currentResult'], isNull);
    final counts = v.diagnostics()['counts'] as Map;
    expect(counts['expiredByTimer'], 1);
    expect(counts['expiredOnArrival'], 0);
    expect(counts['expired'], 1);
    v.dispose();
  });

  testWidgets(
      'geometry fencing, duplicates and skip do not corrupt result ordering',
      (tester) async {
    final v = VisionSessionController();
    bind(v);
    v.dispatch(event(4, 3, frame: 10));
    v.dispatch(event(5, 4, frame: 18));
    v.dispatch(event(3, 5, frame: 16));
    expect(v.result?.frameId, 16);
    v.dispatch(event(2, 5, frame: 19));
    v.dispatch(event(2, 4, frame: 19));
    v.dispatch(event(2, 6, frame: 15));
    expect(v.result?.frameId, 16);
    v.beginGeometryChange();
    expect(v.result, isNull);
    v.dispatch(event(2, 7, frame: 21));
    v.finishGeometryChange(applied: true);
    expect(v.geometry, isNull);
    v.dispatch(event(1, 8)); // old geometry snapshot
    expect(v.geometry, isNull);
    v.dispatch(event(12, 9));
    v.dispatch(event(2, 80, geometry: 1, frame: 80));
    v.dispatch(event(2, 81, session: 'old', geometry: 2, frame: 81));
    v.dispatch(event(4, 10, geometry: 2, frame: 22));
    expect(v.result?.frameId, 22);
    v.dispatch(event(2, 11, geometry: 2, frame: 24));
    expect(v.personCount, 0);
    expect(v.validPointCount, 0);
    v.dispose();
    await tester.pump(const Duration(seconds: 1));
  });

  testWidgets('failure recovery, snapshot, and old stop after a new binding',
      (tester) async {
    final v = VisionSessionController();
    v.beginBinding();
    v.dispatch(event(18, 1));
    v.confirmSession('active');
    expect(v.model, VisionState.initFailed);
    expect(v.errorCode, 'MODEL_INIT_FAILED');
    bind(v);
    v.dispatch(event(4, 3));
    v.dispatch(event(6, 4, frame: 4));
    expect(v.phase, VisionResultPhase.failed);
    expect(v.result, isNull);
    expect(v.errorCode, 'INFERENCE_FAILED');
    v.dispatch(event(0, 5)); // resubscribe snapshot
    v.dispatch(event(1, 6));
    v.dispatch(event(3, 7, frame: 7));
    expect(v.phase, VisionResultPhase.partial);
    expect((v.diagnostics()['counts'] as Map)['inferenceFailed'], 1);
    v.stop();
    expect(v.model, VisionState.stopped);
    expect(v.geometry, isNull);
    v.beginBinding();
    v.dispatch(event(7, 20));
    v.dispatch(event(0, 1, session: 'next'));
    v.dispatch(event(1, 2, session: 'next'));
    v.confirmSession('next');
    v.dispatch(event(7, 21));
    expect(v.model, VisionState.ready);
    expect(v.sessionId, 'next');
    expect(v.result, isNull);
    v.dispose();
    await tester.pump(const Duration(seconds: 1));
  });

  test(
      'native zoom acknowledgement rejects geometry emitted before the request',
      () {
    final v = VisionSessionController();
    bind(v);
    v.beginGeometryChange();
    v.dispatch(event(1, 3, geometry: 2));
    v.finishGeometryChange(applied: true, nativeFloor: 2);
    expect(v.geometry, isNull);
    v.dispatch(event(1, 4, geometry: 3));
    expect(v.geometry?.geometryId, 3);
    v.beginGeometryChange();
    v.finishGeometryChange(applied: false, nativeFloor: 3);
    expect(v.geometry?.geometryId, 3);
    v.dispose();
  });

  testWidgets('handshake age and detached diagnostics use separate time bases',
      (tester) async {
    final origin = tester.binding.clock.now();
    final v = VisionSessionController(
        elapsed: () => tester.binding.clock.now().difference(origin));
    v.beginBinding();
    v.dispatch(event(0, 1));
    v.dispatch(event(1, 2));
    v.dispatch(event(4, 3));
    await tester.pump(const Duration(milliseconds: 450));
    v.confirmSession('active');
    expect(v.firstInferenceSucceeded, isTrue);
    expect(v.phase, VisionResultPhase.expired);
    expect(v.result, isNull);
    expect(
        v.dispatch({
          'type': 'frame',
          'subjects': ['legacy']
        }),
        isFalse);
    expect(v.dispatch({'type': 'vision.result', 'version': 2}), isTrue);
    expect(v.dispatch({'type': 'vision.state', 'version': 1}), isTrue);
    final json = v.diagnostics();
    expect((json['counts'] as Map)['unsupportedVersion'], 1);
    expect((json['counts'] as Map)['malformed'], 1);
    expect((json['counts'] as Map)['expired'], 1);
    expect((json['counts'] as Map)['expiredOnArrival'], 1);
    expect((json['counts'] as Map)['expiredByTimer'], 0);
    expect((json['timeBasis'] as Map)['channelDelayMs'], isNull);
    v.dispose();
  });

  testWidgets(
      'session counters isolate late events while lifetime counters are retained',
      (tester) async {
    final origin = tester.binding.clock.now();
    final v = VisionSessionController(
        elapsed: () => tester.binding.clock.now().difference(origin));
    bind(v);
    v.dispatch(event(4, 3));
    await tester.pump(const Duration(milliseconds: 450));
    v.dispatch(event(2, 4, frame: 6));
    v.dispatch(event(6, 5, frame: 8));
    final first = v.diagnostics();
    final counts = first['sessionCounts'] as Map;
    expect(first['sessionDurationMs'], 450);
    expect(counts['receivedResultCount'], 3);
    expect(counts['successfulResultCount'], 2);
    expect(counts['personResultCount'], 1);
    expect(counts['noPersonResultCount'], 1);
    expect(counts['partialResultCount'], 1);
    expect(counts['expiredByTimer'], 1);
    expect(counts['inferenceFailed'], 1);
    v.beginBinding();
    v.dispatch(event(0, 1, session: 'next'));
    v.dispatch(event(1, 2, session: 'next'));
    v.dispatch(event(6, 6, session: 'active'));
    v.confirmSession('next');
    v.dispatch(event(4, 3, session: 'next'));
    v.dispatch(event(4, 3, session: 'next'));
    v.dispatch({'type': 'vision.result', 'version': 1, 'sessionId': 'active'});
    v.dispatch({'type': 'vision.result', 'version': 1, 'sessionId': 'next'});
    final next = v.diagnostics();
    final current = next['sessionCounts'] as Map,
        lifetime = next['counts'] as Map;
    expect(current['receivedResultCount'], 2);
    expect(current['successfulResultCount'], 1);
    expect(current['staleOrOutOfOrder'], 1);
    expect(current['malformed'], 1);
    expect(current['expired'], 0);
    expect(current['inferenceFailed'], 0);
    expect(lifetime['staleOrOutOfOrder'], 2);
    expect(lifetime['malformed'], 2);
    expect(lifetime['expired'], 1);
    expect(lifetime['inferenceFailed'], 1);
    v.stop();
    expect(v.diagnostics()['sessionCounts'], isNull);
    v.dispose();
  });
}
