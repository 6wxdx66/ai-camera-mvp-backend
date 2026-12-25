import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_app/vision/vision_event.dart';
import 'package:photo_app/vision/vision_event_parser.dart';

void main() {
  final fixture =
      File('test/fixtures/w05_0_vision_events.json').readAsStringSync();
  Map<String, dynamic> sample(int index) =>
      (jsonDecode(fixture) as List<dynamic>)[index] as Map<String, dynamic>;
  T parse<T extends VisionEvent>(Object? input) {
    final result = parseVisionEvent(input);
    expect(result, isA<VisionParsed>());
    return (result as VisionParsed).event as T;
  }

  void rejects(Object? input, String path, VisionParseIssue issue) {
    final result = parseVisionEvent(input);
    expect(
        result,
        isA<VisionMalformed>()
            .having((value) => value.path, 'path', path)
            .having((value) => value.issue, 'issue', issue));
  }

  Map<String, dynamic> subject(Map<String, dynamic> message) =>
      (message['subjects'] as List).first as Map<String, dynamic>;

  test('all 14 W05.0 fixtures parse with the documented categories', () {
    final messages = jsonDecode(fixture) as List<dynamic>;
    final events = messages.map(parse<VisionEvent>).toList();
    expect(events, hasLength(14));
    expect(events.map((event) => event.type.name), [
      'state',
      'state',
      'geometry',
      'result',
      'result',
      'result',
      'result',
      'result',
      'state',
      'geometry',
      'result',
      'result',
      'state',
      'state',
    ]);
    // An earlier session remains valid as data; stream ordering is external.
    expect(events[11].header.sessionId, 'back-1');
    expect(events[10].header.sessionId, 'front-2');
  });

  test('all model states keep capabilities and initialization errors distinct',
      () {
    final ready = parse<VisionStateEvent>(sample(1));
    expect(ready.state, VisionState.ready);
    expect(ready.capabilities!.maxSubjects, 2);
    expect(ready.capabilities!.poses, isTrue);
    expect(ready.capabilities!.tracking, isFalse);
    expect(ready.capabilities!.boxSources,
        [VisionBoxSource.detector, VisionBoxSource.poseDerived]);
    expect(ready.capabilities!.keypointNames, ['nose', 'leftEye']);
    expect(parse<VisionStateEvent>(sample(0)).state, VisionState.loading);
    expect(parse<VisionStateEvent>(sample(12)).state, VisionState.unsupported);
    final failed = parse<VisionStateEvent>(sample(13));
    expect(failed.state, VisionState.initFailed);
    expect(failed.error!.code, 'MODEL_INIT_FAILED');
    expect(failed.error!.retryable, isTrue);
    for (final state in [VisionState.uninitialized, VisionState.stopped]) {
      final event = parse<VisionStateEvent>(sample(0)..['state'] = state.name);
      expect(event.state, state);
      expect(event.capabilities, isNull);
    }
  });

  test('single and multiple people preserve source and optional confidence',
      () {
    final person = parse<VisionResultEvent>(sample(3)).subjects!.single;
    expect(person.detectionConfidence, .91);
    expect(person.boxSource, VisionBoxSource.detector);
    expect(person.trackingId, isNull);
    expect(person.keypoints.single.confidence, isNull);
    final people = parse<VisionResultEvent>(sample(4)).subjects!;
    expect(people.map((item) => item.subjectId), ['left', 'right']);
    expect(people.last.boxSource, VisionBoxSource.poseDerived);
    expect(people.last.detectionConfidence, isNull);
    expect(people.every((item) => item.trackingId == null), isTrue);
  });

  test('no person, partial pose, failed inference and skipped frame differ',
      () {
    final empty = parse<VisionResultEvent>(sample(5));
    expect(empty.status, VisionResultStatus.ok);
    expect(empty.subjects, isEmpty);
    final partial = parse<VisionResultEvent>(sample(6));
    expect(partial.status, VisionResultStatus.partial);
    final points = partial.subjects!.single.keypoints;
    expect(points.first.visibility, .78);
    expect(points.last.name, 'leftEye');
    expect(points.last.valid, isFalse);
    expect(points.last.position, isNull);
    expect(partial.subjects!.single.occlusion, isNull);
    final failed = parse<VisionResultEvent>(sample(7));
    expect(failed.status, VisionResultStatus.inferenceFailed);
    expect(failed.error!.code, 'INFERENCE_FAILED');
    expect(failed.subjects, isNull);
    final skipped = parse<VisionResultEvent>(sample(7)
      ..remove('error')
      ..['status'] = 'skipped');
    expect(skipped.status, VisionResultStatus.skipped);
    expect(skipped.subjects, isNull);
    expect(skipped.inferenceMs, isNull);
  });

  test('front and rear geometry preserve spaces, matrix and mirror flag', () {
    final rear = parse<VisionGeometryEvent>(sample(2));
    final front = parse<VisionGeometryEvent>(sample(9));
    expect(rear.lens, VisionLens.back);
    expect(rear.previewMirrored, isFalse);
    expect(front.lens, VisionLens.front);
    expect(front.previewMirrored, isTrue);
    expect(front.analysisSizePx.width, 800);
    expect(front.analysisCropPx.bottom, 600);
    expect(front.previewSizePx.height, 1440);
    expect(front.aspectRatio, VisionAspectRatio.fourThree);
    expect(front.rotationDegrees, 90);
    expect(front.space, VisionCoordinateSpace.uprightCropNormalized);
    expect(front.toPreviewPx, [-1080.0, 0, 1080, 0, 1440, 0, 0, 0, 1]);
    expect(
        parse<VisionGeometryEvent>(sample(9)..['previewMirrored'] = false)
            .previewMirrored,
        isFalse);
  });

  test('out-of-frame boxes and extension point names remain intact', () {
    final message = sample(3);
    final item = subject(message);
    item['box'] = [-.12, 0, 1.25, 1];
    item['trackingId'] = 'in-session-id';
    item['keypoints'] = [
      {
        'name': 'leftThumb',
        'valid': true,
        'x': 1.1,
        'y': -.2,
        'confidence': null,
        'extraDepth': 42
      },
    ];
    message['futureEnvelope'] = {'ignored': true};
    final person = parse<VisionResultEvent>(message).subjects!.single;
    expect(person.box!.left, -.12);
    expect(person.box!.right, 1.25);
    expect(person.trackingId, 'in-session-id');
    expect(person.keypoints.single.name, 'leftThumb');
    expect(person.keypoints.single.position!.y, -.2);
    expect(person.keypoints.single.confidence, isNull);
  });

  test('unknown protocol versions and event kinds have independent outcomes',
      () {
    expect(
        parseVisionEvent(sample(0)..['version'] = 2),
        isA<VisionUnsupportedVersion>()
            .having((value) => value.version, 'version', 2));
    expect(
        parseVisionEvent({'type': 'vision.telemetry'}),
        isA<VisionIgnored>().having((value) => value.reason, 'reason',
            VisionIgnoreReason.unknownVisionType));
  });

  test('legacy frame and preview lifecycle events are ignored', () {
    for (final event in [
      {'type': 'frame', 'subjects': [], 'brightness': 127, 'timestampMs': 320},
      {'previewRecovering': true, 'sessionId': 's'},
      {'previewRecovered': true, 'previousSessionId': 's'},
      {'filterPreviewUnavailable': true, 'cameraRecovered': false},
      null,
      [1, 2],
    ]) {
      expect(
          parseVisionEvent(event),
          isA<VisionIgnored>().having((result) => result.reason, 'reason',
              VisionIgnoreReason.nonVisionEvent));
    }
  });

  test('StandardMessageCodec and JSON decode to equivalent typed events', () {
    const codec = StandardMessageCodec();
    for (final index in [1, 3, 4, 9, 13]) {
      final channel = codec.decodeMessage(codec.encodeMessage(sample(index)));
      expect(channel, isA<Map<Object?, Object?>>());
      final direct = parse<VisionEvent>(sample(index));
      final fromChannel = parse<VisionEvent>(channel);
      expect(fromChannel.type, direct.type);
      expect(fromChannel.header.sessionId, direct.header.sessionId);
      expect(fromChannel.header.eventSeq, direct.header.eventSeq);
    }
    final channel = codec.decodeMessage(codec.encodeMessage(sample(3)));
    expect(parse<VisionResultEvent>(channel).subjects!.single.box!.bottom, .92);
  });

  test('parsed nested lists are immutable and own their inputs', () {
    final message = sample(3);
    final parsed = parse<VisionResultEvent>(message);
    final item = subject(message);
    (item['box'] as List)[0] = 9;
    ((item['keypoints'] as List).first as Map)['x'] = 8;
    (message['subjects'] as List).clear();
    expect(parsed.subjects!.single.box!.left, .2);
    expect(parsed.subjects!.single.keypoints.single.position!.x, .45);
    expect(parsed.subjects!.clear, throwsUnsupportedError);
    expect(parsed.subjects!.single.keypoints.clear, throwsUnsupportedError);
    final geometry = sample(9);
    final bits = parse<VisionGeometryEvent>(geometry);
    (geometry['toPreviewPx'] as List).clear();
    expect(bits.toPreviewPx.first, -1080);
    expect(bits.toPreviewPx.clear, throwsUnsupportedError);
    final ready = sample(1);
    final caps = parse<VisionStateEvent>(ready).capabilities!;
    ((ready['capabilities'] as Map)['keypointNames'] as List).clear();
    expect(caps.keypointNames, ['nose', 'leftEye']);
    expect(caps.boxSources.clear, throwsUnsupportedError);
  });

  test('missing fields and conditional payload requirements are diagnosed', () {
    rejects(sample(0)..remove('sessionId'), r'$.sessionId',
        VisionParseIssue.required);
    rejects(sample(1)..remove('capabilities'), r'$.capabilities',
        VisionParseIssue.required);
    rejects(sample(5)..remove('subjects'), r'$.subjects',
        VisionParseIssue.required);
    rejects(sample(7)..remove('error'), r'$.error', VisionParseIssue.required);
    rejects(sample(13)..remove('error'), r'$.error', VisionParseIssue.required);
    rejects(sample(7)..['subjects'] = [], r'$.subjects',
        VisionParseIssue.inconsistent);
  });

  test('capability point names allow an empty array and reject null', () {
    final ready = sample(1);
    final capabilities = ready['capabilities'] as Map;
    capabilities['keypointNames'] = [];
    expect(parse<VisionStateEvent>(ready).capabilities!.keypointNames, isEmpty);
    capabilities['keypointNames'] = null;
    rejects(ready, r'$.capabilities.keypointNames', VisionParseIssue.required);
  });

  test('partial needs evidence from a valid point or an independent box', () {
    rejects(sample(6)..['subjects'] = [], r'$.subjects',
        VisionParseIssue.inconsistent);
    final message = sample(6);
    final person = subject(message);
    person['keypoints'] = [
      {'name': 'nose', 'valid': false}
    ];
    rejects(message, r'$.subjects', VisionParseIssue.inconsistent);
    person['box'] = [.1, .2, .8, .9];
    person['boxSource'] = 'poseDerived';
    rejects(message, r'$.subjects', VisionParseIssue.inconsistent);
    person['boxSource'] = 'detector';
    expect(parse<VisionResultEvent>(message).subjects!.single.boxSource,
        VisionBoxSource.detector);
  });

  test('successful results require finite measured inference duration', () {
    for (final index in [5, 6]) {
      rejects(sample(index)..remove('inferenceMs'), r'$.inferenceMs',
          VisionParseIssue.required);
      for (final value in [-1, double.nan, double.infinity]) {
        rejects(sample(index)..['inferenceMs'] = value, r'$.inferenceMs',
            VisionParseIssue.range);
      }
    }
    expect(parse<VisionResultEvent>(sample(7)).inferenceMs, isNull);
    expect(parse<VisionResultEvent>(sample(7)..['inferenceMs'] = 3).inferenceMs,
        3);
  });

  test('invalid keypoints reject coordinates even when they are finite', () {
    final message = sample(6);
    final point = (subject(message)['keypoints'] as List).last as Map;
    point['x'] = .5;
    rejects(
        message, r'$.subjects[0].keypoints[1]', VisionParseIssue.inconsistent);
  });

  test('invalid numeric, enum, and boolean fields are rejected', () {
    rejects(
        sample(0)..['eventSeq'] = -1, r'$.eventSeq', VisionParseIssue.range);
    rejects(sample(0)..['emittedAtMs'] = 1000.0, r'$.emittedAtMs',
        VisionParseIssue.type);
    rejects(sample(2)..['rotationDegrees'] = 45, r'$.rotationDegrees',
        VisionParseIssue.range);
    rejects(sample(2)..['previewMirrored'] = 0, r'$.previewMirrored',
        VisionParseIssue.type);
    rejects(sample(2)..['analysisSizePx'] = [0, 600], r'$.analysisSizePx[0]',
        VisionParseIssue.range);
    rejects(sample(2)..['previewSizePx'] = [1080, -1], r'$.previewSizePx[1]',
        VisionParseIssue.range);
    rejects(sample(3)..['inferenceMs'] = double.nan, r'$.inferenceMs',
        VisionParseIssue.range);
    rejects(sample(3)..['inferenceMs'] = '23', r'$.inferenceMs',
        VisionParseIssue.type);
    rejects(sample(3)..['frameId'] = -3, r'$.frameId', VisionParseIssue.range);
  });

  test('malformed matrices and out-of-bounds crop and content are rejected',
      () {
    rejects(sample(2)..['toPreviewPx'] = [1, 2], r'$.toPreviewPx',
        VisionParseIssue.range);
    rejects(sample(2)..['toPreviewPx'] = List.filled(9, 0), r'$.toPreviewPx',
        VisionParseIssue.inconsistent);
    final matrix = sample(2);
    (matrix['toPreviewPx'] as List)[0] = double.infinity;
    rejects(matrix, r'$.toPreviewPx[0]', VisionParseIssue.range);
    rejects(sample(2)..['analysisCropPx'] = [0, 0, 801, 600],
        r'$.analysisCropPx', VisionParseIssue.range);
    rejects(sample(2)..['analysisCropPx'] = [8, 0, 8, 600], r'$.analysisCropPx',
        VisionParseIssue.range);
    rejects(sample(2)..['contentRectPx'] = [0, 0, 1080, 1441],
        r'$.contentRectPx', VisionParseIssue.range);
  });

  test('duplicate people and point names reject the frame with a precise path',
      () {
    final duplicates = sample(4);
    final people = duplicates['subjects'] as List;
    (people[1] as Map)['subjectId'] = (people[0] as Map)['subjectId'];
    rejects(duplicates, r'$.subjects[1].subjectId', VisionParseIssue.duplicate);
    final points = sample(3);
    final item = subject(points);
    (item['keypoints'] as List).add({'name': 'nose', 'valid': false});
    rejects(
        points, r'$.subjects[0].keypoints[1].name', VisionParseIssue.duplicate);
  });

  test(
      'invalid point, box and confidence structures reject typed events safely',
      () {
    final message = sample(3);
    final item = subject(message);
    final point = (item['keypoints'] as List).single as Map;
    point.remove('y');
    rejects(
        message, r'$.subjects[0].keypoints[0].y', VisionParseIssue.required);
    point['y'] = double.negativeInfinity;
    rejects(message, r'$.subjects[0].keypoints[0].y', VisionParseIssue.range);
    point['y'] = .25;
    item['keypoints'] = [42];
    rejects(message, r'$.subjects[0].keypoints[0]', VisionParseIssue.type);
    item['keypoints'] = [];
    item['detectionConfidence'] = 1.01;
    rejects(
        message, r'$.subjects[0].detectionConfidence', VisionParseIssue.range);
    item['detectionConfidence'] = null;
    item.remove('boxSource');
    rejects(message, r'$.subjects[0].boxSource', VisionParseIssue.inconsistent);
    item['boxSource'] = 'detector';
    item['box'] = [.5, .5, .3, .8];
    rejects(message, r'$.subjects[0].box', VisionParseIssue.range);
  });

  test('only compatible time ordering is accepted, capture time stays optional',
      () {
    expect(parse<VisionResultEvent>(sample(3)).capturedAtMs, isNull);
    expect(
        parse<VisionResultEvent>(sample(3)..['capturedAtMs'] = 1075)
            .capturedAtMs,
        1075);
    rejects(sample(3)..['capturedAtMs'] = 1090, r'$.capturedAtMs',
        VisionParseIssue.inconsistent);
    rejects(sample(3)..['completedAtMs'] = 1079, r'$.completedAtMs',
        VisionParseIssue.inconsistent);
    rejects(sample(3)..['completedAtMs'] = 1121, r'$.completedAtMs',
        VisionParseIssue.inconsistent);
  });
}
