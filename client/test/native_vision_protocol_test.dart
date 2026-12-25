import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:photo_app/vision/vision_event.dart';
import 'package:photo_app/vision/vision_event_parser.dart';

void main() {
  test('Kotlin publisher golden parses with the finalized v1 schema', () {
    final file = File('test/fixtures/w05_b1_native_events.json');
    final messages = jsonDecode(file.readAsStringSync()) as List<dynamic>;
    final events = messages.map((message) {
      final parsed = parseVisionEvent(message);
      expect(parsed, isA<VisionParsed>(), reason: message['type'] as String);
      return (parsed as VisionParsed).event;
    }).toList();
    expect(events, hasLength(19));
    expect(events.take(7).map((event) => event.header.eventSeq),
        [1, 2, 3, 4, 5, 6, 7]);
    final ready = events.first as VisionStateEvent;
    expect(ready.capabilities!.maxSubjects, 1);
    expect(ready.capabilities!.keypointNames, hasLength(17));
    final geometry = events[1] as VisionGeometryEvent;
    expect(geometry.previewMirrored, isTrue);
    expect(geometry.toPreviewPx, [-1440, 0, 1260, 0, 1920, 0, 0, 0, 1]);
    final results = events.skip(2).take(5).cast<VisionResultEvent>().toList();
    expect(results.map((event) => event.status), [
      VisionResultStatus.ok,
      VisionResultStatus.partial,
      VisionResultStatus.partial,
      VisionResultStatus.skipped,
      VisionResultStatus.inferenceFailed,
    ]);
    expect(results[0].subjects, isEmpty);
    expect(results[1].subjects!.single.box, isNull);
    final posed = results[2].subjects!.single;
    expect(posed.boxSource, VisionBoxSource.poseDerived);
    expect(posed.detectionConfidence, isNull);
    expect(posed.trackingId, isNull);
    expect(posed.keypoints.where((point) => point.valid), hasLength(2));
    expect(
        posed.keypoints
            .where((point) => !point.valid)
            .every((point) => point.position == null),
        isTrue);
    expect(results.take(3).map((event) => event.inferenceMs), [20, 20, 20]);
    expect(results.every((event) => event.capturedAtMs == null), isTrue);
    expect(results[3].subjects, isNull);
    expect(results[3].inferenceMs, isNull);
    expect(results[4].error!.code, 'INFERENCE_FAILED');
  });

  test(
      'Kotlin states, full pose, gapped frames and snapshot parse independently',
      () {
    final file = File('test/fixtures/w05_b1_native_events.json');
    final messages = jsonDecode(file.readAsStringSync()) as List<dynamic>;
    final events = messages.skip(7).map((message) {
      return (parseVisionEvent(message) as VisionParsed).event;
    }).toList();
    expect(events.whereType<VisionStateEvent>().map((event) => event.state), [
      VisionState.stopped,
      VisionState.loading,
      VisionState.ready,
      VisionState.ready,
      VisionState.loading,
      VisionState.initFailed,
    ]);
    final geometry = events.whereType<VisionGeometryEvent>().toList();
    expect(geometry.map((event) => event.geometryId), [1, 2, 2]);
    expect(geometry.map((event) => event.rotationDegrees), [0, 180, 180]);
    expect(geometry.first.previewMirrored, isFalse);
    expect(geometry.first.toPreviewPx, [1440, 0, -180, 0, 1920, 0, 0, 0, 1]);
    final results = events.whereType<VisionResultEvent>().toList();
    expect(results.map((event) => event.frameId), [101, 104, 109]);
    expect(results.map((event) => event.header.eventSeq), [4, 6, 9]);
    expect(results.map((event) => event.geometryId), [1, 2, 2]);
    expect(results.take(2).map((event) => event.status),
        [VisionResultStatus.ok, VisionResultStatus.ok]);
    final points = results.first.subjects!.single.keypoints;
    expect(points.every((point) => point.valid), isTrue);
    expect(points.map((point) => point.name), [
      'nose',
      'leftEye',
      'rightEye',
      'leftEar',
      'rightEar',
      'leftShoulder',
      'rightShoulder',
      'leftElbow',
      'rightElbow',
      'leftWrist',
      'rightWrist',
      'leftHip',
      'rightHip',
      'leftKnee',
      'rightKnee',
      'leftAnkle',
      'rightAnkle',
    ]);
    final snapshot = events[7] as VisionStateEvent;
    final snapshotGeometry = events[8] as VisionGeometryEvent;
    expect(snapshot.capabilities!.keypointNames,
        points.map((point) => point.name));
    expect(snapshot.header.sessionId, snapshotGeometry.header.sessionId);
    expect(snapshotGeometry.header.eventSeq, snapshot.header.eventSeq + 1);
    expect(results.last.inferenceMs, 21);
    expect((events.last as VisionStateEvent).error!.code, 'MODEL_INIT_FAILED');
  });
}
