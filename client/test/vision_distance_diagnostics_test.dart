import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_app/vision/vision_diagnostics_panel.dart';
import 'package:photo_app/vision/vision_distance_measurement.dart';
import 'package:photo_app/vision/vision_pose_overlay.dart';
import 'package:photo_app/vision/vision_session_controller.dart';
import 'package:photo_app/vision/vision_timeline.dart';

const _standing = {
  'leftEye': (.47, .18),
  'rightEye': (.53, .20),
  'nose': (.50, .22),
  'leftEar': (.44, .24),
  'leftShoulder': (.38, .29),
  'rightShoulder': (.62, .29),
  'leftHip': (.44, .52),
  'rightHip': (.56, .52),
  'leftKnee': (.43, .68),
  'rightKnee': (.57, .68),
  'leftAnkle': (.42, .84),
  'rightAnkle': (.58, .86),
};

class _Feed {
  _Feed({bool debug = true}) {
    timeline = debug ? VisionTimeline(elapsed: () => time) : null;
    controller = VisionSessionController(
        timeline: timeline, elapsed: () => time, trackGuidance: true);
  }

  late final VisionSessionController controller;
  late final VisionTimeline? timeline;
  Duration time = Duration.zero;
  String session = 'private-session-a';
  int seq = 0;
  final fixture = jsonDecode(
          File('test/fixtures/w05_b1_native_events.json').readAsStringSync())
      as List;

  void bind({bool confirm = true}) {
    controller.beginBinding();
    controller.dispatch(
        {...fixture.first as Map, 'sessionId': session, 'eventSeq': ++seq});
    geometry(1);
    if (confirm) controller.confirmSession(session);
  }

  void geometry(int id) => controller.dispatch({
        ...fixture[1] as Map,
        'sessionId': session,
        'eventSeq': ++seq,
        'geometryId': id,
        'lens': 'back',
        'aspectRatio': '4:3',
        'previewMirrored': false,
        'previewSizePx': [480, 640],
        'contentRectPx': [0, 0, 480, 640],
        'toPreviewPx': [480, 0, 0, 0, 640, 0, 0, 0, 1],
      });

  void frame(int id,
      {int geo = 1,
      int age = 30,
      Map<String, (double, double)> points = _standing}) {
    final native = 10000 + time.inMilliseconds;
    controller.dispatch({
      'type': 'vision.result',
      'version': 1,
      'sessionId': session,
      'eventSeq': ++seq,
      'geometryId': geo,
      'frameId': id,
      'frameReceivedAtMs': native,
      'completedAtMs': native + age,
      'emittedAtMs': native + age,
      'inferenceMs': age.toDouble(),
      'status': 'ok',
      'subjects': [
        if (points.isNotEmpty)
          {
            'subjectId': 'private-subject',
            'keypoints': [
              for (final entry in points.entries)
                {
                  'name': entry.key,
                  'valid': true,
                  'x': entry.value.$1,
                  'y': entry.value.$2,
                },
            ],
          },
      ],
    });
  }

  Map<String, Object?> block({bool history = false}) => controller.diagnostics(
          includeDistanceHistory: history)['distanceMeasurement']
      as Map<String, Object?>;
}

void main() {
  test(
      'even median, asymmetry, and invalid endpoints are explicit and JSON safe',
      () {
    final value = VisionDistanceMeasurement.fromProjection(
        const Rect.fromLTWH(20, 40, 300, 400), {
      'nose': 118,
      'leftEye': 108,
      'rightEye': 112,
      'leftEar': 120,
      'leftAnkle': 340,
      'rightAnkle': 380,
      'rightWrist': 52,
      'leftWrist': double.infinity,
      'rightKnee': double.nan,
      'leftKnee': 440,
    });
    expect(value.pointCount, 7);
    expect(value.faceCount, 4);
    expect(value.highestFaceY, 108);
    expect(value.medianFaceY, 115);
    expect(value.a.ratio, closeTo(.82, 1e-9));
    expect(value.b.ratio, closeTo(.68, 1e-9));
    expect(value.c.ratio, closeTo(.6125, 1e-9));
    expect(jsonEncode(value.toJson()), isNot(contains('Infinity')));

    final inverted = VisionDistanceMeasurement.fromProjection(
        const Rect.fromLTWH(0, 0, 100, 100),
        {'nose': 75, 'leftAnkle': 20, 'rightAnkle': 25});
    expect(inverted.a.ratio, .55);
    expect(inverted.b.reason, 'nonPositiveSpan');
    expect(inverted.c.reason, 'nonPositiveSpan');
    final noFace = VisionDistanceMeasurement.fromProjection(
        const Rect.fromLTWH(0, 0, 100, 100),
        {'leftAnkle': 70, 'rightAnkle': 80});
    expect(noFace.b.reason, 'missingFace');
    final noAnkles = VisionDistanceMeasurement.fromProjection(
        const Rect.fromLTWH(0, 0, 100, 100), {'nose': 20});
    expect(noAnkles.c.reason, 'missingAnkles');
    final invalidView = VisionDistanceMeasurement.fromProjection(
        const Rect.fromLTWH(0, 0, 100, double.infinity), {});
    expect(invalidView.c.reason, 'invalidVisibleRegion');
    expect(() => jsonEncode(invalidView.toJson()), returnsNormally);
  });

  testWidgets(
      'accepted RAW frames are unique and stale or rejected values do not leak',
      (tester) async {
    final feed = _Feed();
    final v = feed.controller;
    addTearDown(v.dispose);
    feed.bind(confirm: false);
    feed.timeline!.zoom = 1.5;
    feed.time = const Duration(milliseconds: 50);
    feed.frame(1);
    feed.time = const Duration(milliseconds: 80);
    v.confirmSession(feed.session);
    final first = v.currentDistanceMeasurement!;
    expect(first.tMs, 50);
    expect(first.nativeReceivedAtMs, 10050);
    expect(first.zoom, 1.5);
    expect(first.candidateState.name, 'pending');
    expect(first.wouldAdmit, isFalse);
    expect(first.measurement.c.ratio, closeTo(.64, 1e-9));
    final events = feed.block(history: true)['records'] as List;
    feed.frame(1);
    feed.frame(2, geo: 2);
    feed.frame(2, age: 500);
    expect(v.currentDistanceMeasurement, same(first));
    expect(feed.block(history: true)['records'], events);
    feed.timeline!.mode = 'stable';
    feed.frame(2);
    expect(v.currentDistanceMeasurement!.measurement.toJson(),
        first.measurement.toJson());
    expect(feed.block()['observedCount'], 2);
    feed.time = const Duration(milliseconds: 600);
    expect(v.currentDistanceMeasurement, isNull);
    await tester.pump(const Duration(milliseconds: 450));
    expect(feed.block()['current'], isNull);
    expect(feed.block()['recordCount'], 2);
  });

  testWidgets(
      'sessions, geometry changes, absence and stop clear only current data',
      (tester) async {
    final feed = _Feed();
    final v = feed.controller;
    addTearDown(v.dispose);
    feed.bind();
    feed.frame(1);
    v.stop(reason: 'lensSwitch');
    expect(v.currentDistanceMeasurement, isNull);
    feed.session = 'private-session-b';
    feed.bind();
    feed.frame(1);
    final records = feed.block(history: true)['records'] as List;
    expect(records.map((r) => r['sessionAlias']), [1, 2]);
    expect(records.map((r) => r['frameId']), [1, 1]);
    expect(jsonEncode(records), isNot(contains('private-')));
    v.beginGeometryChange();
    expect(v.currentDistanceMeasurement, isNull);
    feed.geometry(2);
    v.finishGeometryChange(applied: true);
    expect(v.currentDistanceMeasurement, isNull);
    feed.frame(2, geo: 2);
    expect(v.currentDistanceMeasurement!.geometryId, 2);
    feed.geometry(3);
    expect(v.currentDistanceMeasurement, isNull);
    feed.frame(3, geo: 3, points: {});
    expect(v.currentDistanceMeasurement!.measurement.c.ratio, isNull);
    expect(v.currentDistanceMeasurement!.measurement.c.reason, 'noSubject');
    v.stop(reason: 'background');
    expect(feed.block()['current'], isNull);
    expect(feed.block()['observedCount'], 4);
    expect(feed.block()['missingCount'], 1);
  });

  testWidgets('a manual round drops earlier queued receipts and resets history',
      (_) async {
    final feed = _Feed();
    addTearDown(feed.controller.dispose);
    feed.bind(confirm: false);
    feed.frame(1);
    feed.timeline!.reset();
    feed.controller.confirmSession(feed.session);
    expect(feed.block(history: true)['records'], isEmpty);
    expect(feed.block()['current'], isNull);
    feed.time = const Duration(milliseconds: 41);
    feed.frame(2);
    expect(feed.controller.currentDistanceMeasurement!.round, 2);
    expect(feed.controller.currentDistanceMeasurement!.tMs, 41);
    feed.timeline!.reset();
    expect(feed.block()['observedCount'], 0);
    expect(feed.block()['firstMeasurementTMs'], isNull);
    expect(feed.block()['lastMeasurementTMs'], isNull);
    expect(feed.block(history: true)['records'], isEmpty);
  });

  testWidgets(
      'distance history is bounded and only full export serializes records',
      (_) async {
    final feed = _Feed();
    addTearDown(feed.controller.dispose);
    feed.bind();
    expect(feed.block(history: true)['records'], isEmpty);
    for (var i = 1; i <= 302; i++) {
      feed.time = Duration(milliseconds: i * 180);
      feed.frame(i);
    }
    final summary = feed.block();
    expect(summary['capacity'], 300);
    expect(summary['recordCount'], 300);
    expect(summary['overwrittenCount'], 2);
    expect(summary['observedCount'], 302);
    expect(summary['measurementCount'], 302);
    expect(summary['cMeasurementCount'], 302);
    expect(summary['firstMeasurementTMs'], 180);
    expect(summary['lastMeasurementTMs'], 302 * 180);
    expect(summary, isNot(contains('records')));
    final full = feed.block(history: true);
    final rows = full['records'] as List;
    expect(rows.first['frameId'], 3);
    expect(rows.last['frameId'], 302);
    expect(full, feed.block(history: true));
    final bytes = utf8.encode(jsonEncode(full)).length;
    expect(bytes, lessThan(320 * 1024));
    // ignore: avoid_print
    print('Distance diagnostics full 300-row block: $bytes bytes');
    expect(jsonEncode(full), isNot(contains('keypoints')));
    final legacy = feed.controller.diagnostics(includeGuidanceEvidence: true);
    expect((legacy['timeline'] as Map)['critical'], isNotNull);
    expect((legacy['guidanceEvidence'] as Map)['records'], isA<List>());
    expect((legacy['guidanceAdmission'] as Map)['ruleVersion'], 'W06.0-3');
  });

  testWidgets('non-diagnostic controller does not calculate or retain measures',
      (_) async {
    final feed = _Feed(debug: false);
    addTearDown(feed.controller.dispose);
    feed.bind();
    feed.frame(1);
    expect(feed.controller.poseValidity.canAssessFullBody, isTrue);
    expect(feed.controller.poseValidity.distanceMeasurement, isNull);
    expect(feed.controller.currentDistanceMeasurement, isNull);
    expect(feed.controller.diagnostics(includeDistanceHistory: true),
        isNot(contains('distanceMeasurement')));
  });

  testWidgets(
      'expanded Debug panel shows missing, valid and cleared measurements',
      (tester) async {
    final feed = _Feed();
    addTearDown(feed.controller.dispose);
    final options = ValueNotifier(const VisionOverlayOptions());
    addTearDown(options.dispose);
    final visible = ValueNotifier(true);
    addTearDown(visible.dispose);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(320, 510));
    await tester.pumpWidget(MaterialApp(
      home: Scaffold(
          body: ValueListenableBuilder(
        valueListenable: visible,
        builder: (_, open, __) => open
            ? VisionDiagnosticsPanel(
                controller: feed.controller,
                overlayOptions: options,
                overlayDiagnostics: () => {},
                onCalibration: () {},
                onClose: () => visible.value = false,
                lens: 'back',
                aspectRatio: '4:3')
            : const Text('取景恢复'),
      )),
    ));
    expect(find.textContaining('C 脸踝稳健值 —'), findsOneWidget);
    feed.bind();
    feed.frame(1);
    await tester.pump();
    expect(find.textContaining('C 脸踝稳健值 64.0%'), findsOneWidget);
    feed.frame(2, points: {..._standing}..remove('leftAnkle'));
    await tester.pump();
    expect(find.textContaining('C 脸踝稳健值 — (missingAnkles)'), findsOneWidget);
    await tester.binding.setSurfaceSize(const Size(480, 260));
    await tester.pump();
    expect(tester.takeException(), isNull);
    await tester.tap(find.byTooltip('关闭视觉诊断'));
    await tester.pump();
    expect(find.text('取景恢复'), findsOneWidget);
  });
}
