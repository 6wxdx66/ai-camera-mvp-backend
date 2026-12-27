import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_app/vision/vision_calibration.dart';
import 'package:photo_app/vision/vision_calibration_annotation.dart';
import 'package:photo_app/vision/vision_calibration_page.dart';
import 'package:photo_app/vision/vision_event.dart';

class _MemoryCalibrationStore extends VisionCalibrationStore {
  _MemoryCalibrationStore() : super(Directory.systemTemp);
  final records = <Map<String, Object?>>[];
  Map<String, Object?>? get written => records.lastOrNull;

  @override
  Future<void> save(Map<String, Object?> record) async => records.add(record);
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

const _surfaceKey = ValueKey('calibration-marker-surface');

Future<void> _tapMark(WidgetTester tester, Offset normalized) async {
  final area = tester.getRect(find.byKey(_surfaceKey));
  await tester.tapAt(area.topLeft +
      Offset(area.width * normalized.dx, area.height * normalized.dy));
  await tester.pump();
}

Map _annotations(_MemoryCalibrationStore store, String frame) =>
    (store.written!['annotations'] as Map)[frame] as Map;

Future<void> _saveReview(WidgetTester tester) async {
  final checkbox = find.byType(Checkbox);
  await tester.ensureVisible(checkbox);
  if (!tester.widget<Checkbox>(checkbox).value!) await tester.tap(checkbox);
  await tester.pump();
  final save = find.text('计算并保存');
  await tester.ensureVisible(save);
  await tester.tap(save);
  await tester.pumpAndSettle();
}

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
    for (final marks in [analysisMarks, rearMarks]) {
      for (final marker in calibrationMarkers) {
        expect(store.written, isNull);
        await _tapMark(tester, marks[marker]!);
      }
    }
    expect(find.text('保存为待重测'), findsOneWidget);
    await _saveReview(tester);
    expect(store.written?['status'], 'within_threshold',
        reason: store.written?['reason']?.toString());
    expect(store.written?['validPointCount'], 5);
    expect(find.text('复制当前组'), findsOneWidget);
    expect(find.text('重新采集'), findsOneWidget);
    expect(_annotations(store, 'analysis')['A']['zoomAtTap'], 1);
    expect(
        _annotations(store, 'preview')['A']['renderedRectAtTap'], hasLength(4));
  });

  for (final dpr in [1.5, 3.0]) {
    testWidgets('zoomed viewport at DPR $dpr saves the original image point',
        (tester) async {
      tester.view.physicalSize = Size(420 * dpr, 750 * dpr);
      tester.view.devicePixelRatio = dpr;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final image = File('calibration/w033-fixed-chart.png').readAsBytesSync();
      final pair = VisionCalibrationPair(calibrationPayload(
          image: image, size: [(300 * dpr).round(), (400 * dpr).round()]));
      final store = _MemoryCalibrationStore();
      final home = VisionCalibrationReview(
        pair: pair,
        logicalSize: const Size(300, 400),
        dpr: dpr,
        landscape: false,
        store: store,
        records: const {},
        currentGeometry: () => pair.geometry,
        validate: () async => true,
      );
      await tester.pumpWidget(MaterialApp(home: home));
      await tester.tap(find.byTooltip('标注 C'));
      final zoom = find.byTooltip('放大（最高 8 倍）');
      await tester.ensureVisible(zoom);
      await tester.tap(zoom);
      await tester.pump();
      await _tapMark(tester, analysisMarks['C']!);
      await tester.tap(find.byTooltip('还原缩放'));
      await tester.pump();
      for (final marker in ['A', 'B', 'D', 'E']) {
        await _tapMark(tester, analysisMarks[marker]!);
      }
      await _tapMark(tester, rearMarks['A']!);
      final clear = find.byTooltip('清除本帧标记');
      await tester.ensureVisible(clear);
      await tester.tap(clear);
      await tester.pump();
      expect(find.text('分析 5/5'), findsOneWidget);
      expect(find.text('预览 0/5'), findsOneWidget);
      for (final marker in calibrationMarkers) {
        await _tapMark(tester, rearMarks[marker]!);
      }
      await _saveReview(tester);
      final mark = _annotations(store, 'analysis')['C'] as Map;
      expect(mark['zoomAtTap'], 3);
      expect(mark['pixel'][0], closeTo(147, .00001));
      expect(mark['pixel'][1], closeTo(204, .00001));
      expect(store.written!['status'], 'within_threshold');
    });
  }

  testWidgets(
      'landscape viewport keeps 4:3 image and pinch or pan does not enter a point',
      (tester) async {
    tester.view.physicalSize = const Size(1440, 720);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final image = File('calibration/w033-fixed-chart.png').readAsBytesSync();
    final pair = VisionCalibrationPair(
        calibrationPayload(image: image, rotation: 90, size: [800, 600]));
    final store = _MemoryCalibrationStore();
    await tester.pumpWidget(MaterialApp(
        home: VisionCalibrationReview(
      pair: pair,
      logicalSize: const Size(400, 300),
      dpr: 2,
      landscape: true,
      store: store,
      records: const {},
      currentGeometry: () => pair.geometry,
      validate: () async => true,
    )));
    final imageFinder = find.byKey(_surfaceKey);
    final initial = tester.getRect(imageFinder);
    expect(initial.width / initial.height, closeTo(4 / 3, .0001));
    expect(initial.height, greaterThan(320));
    final left =
        await tester.startGesture(initial.center - const Offset(30, 0));
    final right =
        await tester.startGesture(initial.center + const Offset(30, 0));
    await left.moveBy(const Offset(-55, 0));
    await right.moveBy(const Offset(55, 0));
    await tester.pump();
    final zoom = tester
        .widget<InteractiveViewer>(find.byType(InteractiveViewer))
        .transformationController!;
    expect(zoom.value.getMaxScaleOnAxis(), greaterThan(1));
    await left.up();
    await right.up();
    await tester.pumpAndSettle();
    await tester.dragFrom(initial.center, const Offset(40, 12));
    await tester.pumpAndSettle();
    expect(find.text('分析 0/5'), findsOneWidget);
    final reset = find.byTooltip('还原缩放');
    await tester.ensureVisible(reset);
    await tester.tap(reset);
    await tester.pump();
    expect(tester.getRect(imageFinder), initial);
    await _tapMark(tester, analysisMarks['A']!);
    expect(find.text('分析 1/5'), findsOneWidget);
    final back = find.text('返回取景');
    await tester.ensureVisible(back);
    await tester.tap(back);
    await tester.pumpAndSettle();
    expect(store.records, isEmpty);
  });

  testWidgets(
      'correct one mark, undo a pixel nudge and repeat blindly with the same PNGs',
      (tester) async {
    tester.view.physicalSize = const Size(840, 1500);
    tester.view.devicePixelRatio = 2;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final bytes = File('calibration/w033-fixed-chart.png').readAsBytesSync();
    final pair = VisionCalibrationPair(calibrationPayload(
      image: bytes,
      lens: 'front',
      matrix: [-600, 0, 600, 0, 800, 0, 0, 0, 1],
    ));
    final snapshot = Uint8List.fromList(bytes);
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

    Future<void> markBoth() async {
      for (final points in [analysisMarks, frontMarks]) {
        for (final name in calibrationMarkers) {
          await _tapMark(tester, points[name]!);
        }
      }
      await _saveReview(tester);
    }

    await markBoth();
    final first = store.written!;
    final before = _annotations(store, 'preview');
    expect(first['status'], 'within_threshold');
    expect(first['group'], 'G07');
    final edit = find.text('改预览 A');
    await tester.ensureVisible(edit);
    await tester.tap(edit);
    await tester.pumpAndSettle();
    final right = find.byTooltip('右移 1 原图像素');
    await tester.ensureVisible(right);
    await tester.tap(right);
    await tester.pump();
    await tester.tap(right);
    await tester.pump();
    final undo = find.byTooltip('撤销上一点');
    await tester.ensureVisible(undo);
    await tester.tap(undo);
    await tester.pump();
    await _saveReview(tester);
    final corrected = _annotations(store, 'preview');
    expect(corrected['A']['pixel'][0] - before['A']['pixel'][0],
        closeTo(1, .000001));
    expect(corrected['A']['pixel'][1], before['A']['pixel'][1]);
    expect(corrected['A']['usedPixelNudge'], true);
    for (final letter in ['B', 'C', 'D', 'E']) {
      expect(corrected[letter], before[letter]);
    }
    expect(store.written!['worstMarker'], 'A');
    expect(store.written!['attemptKind'], 'correction');

    final repeat = find.text('同双帧盲测');
    await tester.ensureVisible(repeat);
    await tester.tap(repeat);
    await tester.pumpAndSettle();
    expect(find.text('分析 0/5'), findsOneWidget);
    expect(find.text('预览 0/5'), findsOneWidget);
    expect(find.text('改预览 A'), findsNothing);
    expect(find.byType(Checkbox), findsNothing);
    await markBoth();
    expect(store.written!['captureId'], first['captureId']);
    expect(store.written!['annotationAttempt'], 3);
    expect(store.written!['attemptKind'], 'blind_repeat');
    expect(store.records.map((e) => e['id']).toSet(), hasLength(3));
    expect(pair.analysisImage, snapshot);
    expect(pair.previewImage, snapshot);
  });

  test(
      'annotation inverse uses image offset, original pixels and no DPR conversion',
      () {
    const image = Size(300, 600);
    const pixel = Offset(96, 312);
    for (final viewport in [const Size(500, 400), const Size(250, 200)]) {
      final base = CalibrationImageMapping(viewport, image, Matrix4.identity());
      expect(base.fittedRect.left, closeTo(viewport.width * .3, .0001));
      expect(base.markAt(Offset(base.fittedRect.left - 1, 100)), isNull);
      expect(base.markAt(base.fittedRect.topLeft)?.pixels, Offset.zero);
      expect(base.markAt(base.fittedRect.bottomRight), isNull);
      for (final factor in [1.0, 2.0, 3.0, 7.0]) {
        final pan = Offset(-viewport.width * (factor - 1) * .4,
            -viewport.height * (factor - 1) * .55);
        final matrix = Matrix4.identity()
          ..setEntry(0, 0, factor)
          ..setEntry(1, 1, factor)
          ..setEntry(2, 2, factor)
          ..setEntry(0, 3, pan.dx)
          ..setEntry(1, 3, pan.dy);
        final mapping = CalibrationImageMapping(viewport, image, matrix);
        final point = pan +
            Offset(
              (base.fittedRect.left + viewport.height * .16) * factor,
              viewport.height * .52 * factor,
            );
        final mark = mapping.markAt(point)!;
        expect(mark.zoom, factor);
        expect(mark.pixels.dx, closeTo(pixel.dx, .000001));
        expect(mark.pixels.dy, closeTo(pixel.dy, .000001));
        expect(mark.normalized(image).distance,
            closeTo(const Offset(.32, .52).distance, .000001));
        expect((mapping.positionOf(pixel) - point).distance, lessThan(.000001));
      }
    }
    final edge = CalibrationMark(Offset.zero, 1, Offset.zero & image);
    expect(edge.nudge(const Offset(-1, -1), image).pixels, Offset.zero);
    final far = edge.nudge(const Offset(500, 800), image);
    expect(far.normalized(image).dx, lessThan(1));
    expect(far.normalized(image).dy, lessThan(1));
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

  test('one outlier above 3% fails even when the mean is below 1%', () {
    final result =
        measure(VisionCalibrationPair(calibrationPayload()), reference: {
      ...rearMarks,
      'E': const Offset(.781, .78),
    });
    expect(result['meanError'], lessThan(.01));
    expect(result['maxError'], closeTo(.031, .00001));
    expect(result['worstMarker'], 'E');
    expect(result['status'], 'over_threshold');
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
    final reopened = VisionCalibrationStore(directory);
    final history = await reopened.loadHistory();
    expect(history.single, jsonDecode(jsonEncode(first)));
    await expectLater(
        reopened.save({...first, 'group': 'G03'}), throwsStateError);
    final report = jsonDecode(jsonEncode(
        calibrationReport(resumed, group: 'G01', history: history))) as Map;
    expect((report['groups'] as Map).length, 12);
    expect((report['records'] as List).length, 1);
    expect((report['previousRecords'] as List).single['id'], first['id']);
    expect(report['toolVersion'], 2);
    expect(jsonEncode(report), isNot(contains('analysisImage')));
    expect(jsonEncode(report), isNot(contains('previewImage')));
  });
}
