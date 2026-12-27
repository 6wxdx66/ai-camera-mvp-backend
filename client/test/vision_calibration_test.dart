import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_app/vision/vision_calibration.dart';
import 'package:photo_app/vision/vision_calibration_page.dart';
import 'package:photo_app/vision/vision_event.dart';

class _MemoryCalibrationStore extends VisionCalibrationStore {
  _MemoryCalibrationStore() : super(Directory.systemTemp);
  Map<String, Object?>? written;

  @override
  Future<void> save(Map<String, Object?> record) async => written = record;
}

const analysisMarks = {
  'A': Offset(.2, .19),
  'B': Offset(.78, .22),
  'C': Offset(.49, .51),
  'D': Offset(.24, .72),
  'E': Offset(.75, .78),
};
// Independently hand-specified reference centers on the rendered fixture.
const rearMarks = {
  'A': Offset(.2, .19),
  'B': Offset(.78, .22),
  'C': Offset(.49, .51),
  'D': Offset(.24, .72),
  'E': Offset(.75, .78),
};
const frontMarks = {
  'A': Offset(.8, .19),
  'B': Offset(.22, .22),
  'C': Offset(.51, .51),
  'D': Offset(.76, .72),
  'E': Offset(.25, .78),
};

Map<String, dynamic> calibrationPayload({
  String id = 'fixture-1',
  String lens = 'back',
  String session = 's',
  int geometry = 2,
  String ratio = '4:3',
  int rotation = 0,
  List<num> size = const [600, 800],
  List<num>? matrix,
  List<num>? rect,
  Uint8List? image,
}) =>
    {
      'id': id,
      'analysisImage': image ?? Uint8List(1),
      'previewImage': image ?? Uint8List(1),
      'frameId': 4,
      'zoom': 1.0,
      'analysisReceivedAtMs': 1,
      'previewReadAtMs': 8,
      'displayRotationDegrees': rotation,
      'modelInputSizePx': rotation % 180 == 0 ? [300, 400] : [400, 300],
      'geometry': <String, Object?>{
        'type': 'vision.geometry',
        'version': 1,
        'eventSeq': 1,
        'emittedAtMs': 8,
        'sessionId': session,
        'geometryId': geometry,
        'lens': lens,
        'aspectRatio': ratio,
        'analysisSizePx': [320, 420],
        'analysisCropPx': [10, 10, 310, 410],
        'previewSizePx': size,
        'contentRectPx': rect ?? [0, 0, ...size],
        'space': 'upright_crop_normalized',
        'rotationDegrees': rotation,
        'previewMirrored': lens == 'front',
        'toPreviewPx': matrix ?? [size[0], 0, 0, 0, size[1], 0, 0, 0, 1],
      },
    };

Map<String, Object?> measure(
  VisionCalibrationPair pair, {
  Map<String, Offset> reference = rearMarks,
  VisionGeometryEvent? current,
  Size size = const Size(300, 400),
  bool landscape = false,
  bool stationary = true,
}) =>
    evaluateVisionCalibration(
        pair: pair,
        current: current ?? pair.geometry,
        logicalSize: size,
        dpr: 2,
        landscape: landscape,
        analysis: analysisMarks,
        preview: reference,
        stationary: stationary);

void main() {
  testWidgets('paired manual UI waits for both sets of taps before scoring',
      (tester) async {
    tester.view.physicalSize = const Size(840, 1500);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final image = File('calibration/w033-fixed-chart.png').readAsBytesSync();
    final pair = VisionCalibrationPair(calibrationPayload(image: image));
    final store = _MemoryCalibrationStore();
    await tester.pumpWidget(MaterialApp(
        home: VisionCalibrationReview(
      pair: pair,
      logicalSize: const Size(300, 400),
      dpr: 2,
      landscape: false,
      store: store,
      records: const {},
      currentGeometry: () => pair.geometry,
      validate: () async => true,
    )));
    final surface = find.byKey(const ValueKey('calibration-marker-surface'));
    for (final marks in [analysisMarks, rearMarks]) {
      for (final marker in calibrationMarkers) {
        expect(store.written, isNull);
        final area = tester.getRect(surface);
        final mark = marks[marker]!;
        await tester.tapAt(
            area.topLeft + Offset(area.width * mark.dx, area.height * mark.dy));
        await tester.pump();
      }
    }
    expect(find.text('保存为待重测'), findsOneWidget);
    await tester.tap(find.byType(Checkbox));
    await tester.pump();
    await tester.tap(find.text('计算并保存'));
    await tester.pumpAndSettle();
    expect(store.written?['status'], 'within_threshold',
        reason: store.written?['reason']?.toString());
    expect(store.written?['validPointCount'], 5);
    expect(find.text('复制当前组'), findsOneWidget);
    expect(find.text('重新采集'), findsOneWidget);
  });
  test(
      'twelve groups and pre-uprighted 90, 180 and 270 degree inputs retain their scope',
      () {
    final seen = <String>{};
    for (final lens in VisionLens.values) {
      for (final ratio in VisionAspectRatio.values) {
        for (final landscape in [false, true]) {
          seen.add(calibrationGroup(lens, ratio, landscape));
        }
      }
    }
    expect(seen, calibrationGroupIds.toSet());
    for (final rotation in [0, 90, 180, 270]) {
      final pair =
          VisionCalibrationPair(calibrationPayload(rotation: rotation));
      final result = measure(pair);
      expect(result['status'], 'within_threshold');
      expect(result['validPointCount'], 5);
      expect(result['displayRotationDegrees'], rotation);
    }
    final landscape = VisionCalibrationPair(
        calibrationPayload(ratio: '16:9', size: [960, 540]));
    expect(
        measure(landscape,
            size: const Size(480, 270), landscape: true)['group'],
        'G06');
    final square = VisionCalibrationPair(
        calibrationPayload(ratio: '1:1', size: [600, 600]));
    expect(measure(square, size: const Size(300, 300))['group'], 'G02');
  });

  test(
      'independent references expose wrong translation, scale, mirror and rotation',
      () {
    Map<String, Object?> wrong(List<num> matrix) =>
        measure(VisionCalibrationPair(calibrationPayload(matrix: matrix)));
    expect(
        wrong([600, 0, 18, 0, 800, 0, 0, 0, 1])['status'], 'within_threshold');
    expect(
        wrong([600, 0, 18.1, 0, 800, 0, 0, 0, 1])['status'], 'over_threshold');
    expect(
        wrong([500, 0, 55, 0, 720, 10, 0, 0, 1])['status'], 'over_threshold');
    expect(wrong([-600, 0, 600, 0, 800, 0, 0, 0, 1])['suspectedMirror'], true);
    expect(
        wrong([0, -600, 600, 800, 0, 0, 0, 0, 1])['suspectedRotation'], true);
    final front = VisionCalibrationPair(calibrationPayload(
        lens: 'front', matrix: [-600, 0, 600, 0, 800, 0, 0, 0, 1]));
    expect(measure(front, reference: frontMarks)['status'], 'within_threshold');
  });

  test(
      'inset content uses effective size, with invalid inputs requiring retest',
      () {
    final pair =
        VisionCalibrationPair(calibrationPayload(rect: [30, 60, 570, 740]));
    expect(measure(pair)['effectiveShortSide'], 270);
    expect(measure(pair)['effectivePreviewRect'], [15, 30, 285, 370]);
    expect(measure(pair, size: const Size(310, 400))['status'], 'retest');
    expect(measure(pair, reference: {'A': rearMarks['A']!})['reason'],
        'missing_or_outside_reference');
    expect(measure(pair, stationary: false)['reason'],
        'uncertain_motion_or_marker_quality');
    expect(
        measure(pair,
            current: VisionCalibrationPair(calibrationPayload(session: 'stale'))
                .geometry)['status'],
        'retest');
    expect(
        measure(pair,
            current: VisionCalibrationPair(calibrationPayload(geometry: 3))
                .geometry)['status'],
        'retest');
    final singular = VisionCalibrationPair(
        calibrationPayload(matrix: [1, 0, 0, 1, 0, 0, 0, 0, 1]));
    expect(measure(singular)['reason'], 'invalid_matrix_or_preview_size');
  });

  test(
      'groups recover after restart, retakes replace one group and duplicate IDs are rejected',
      () async {
    final directory =
        await Directory.systemTemp.createTemp('vision-calibration-test-');
    addTearDown(() => directory.delete(recursive: true));
    final store = VisionCalibrationStore(directory);
    final first = measure(VisionCalibrationPair(calibrationPayload()));
    await store.save(first);
    await expectLater(store.save({...first, 'group': 'G02'}), throwsStateError);
    await store.save({...first, 'id': 'other', 'group': 'G02'});
    await store.save({...first, 'id': 'retake'});
    final resumed = await VisionCalibrationStore(directory).load();
    expect(resumed.keys, ['G01', 'G02']);
    expect(resumed['G01']!['id'], 'retake');
    expect(resumed['G02']!['id'], 'other');
    final report =
        jsonDecode(jsonEncode(calibrationReport(resumed, group: 'G01'))) as Map;
    expect((report['groups'] as Map).length, 12);
    expect((report['records'] as List).length, 1);
    expect(jsonEncode(report), isNot(contains('analysisImage')));
    expect(jsonEncode(report), isNot(contains('previewImage')));
  });
}
