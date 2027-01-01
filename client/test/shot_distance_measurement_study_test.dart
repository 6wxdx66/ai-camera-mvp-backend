import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:photo_app/camera/shot_action_result.dart';
import 'package:photo_app/camera/shot_distance_decision.dart';
import 'package:photo_app/vision/guidance_admission.dart';
import 'package:photo_app/vision/pose_validity.dart';
import 'package:photo_app/vision/vision_coordinate_mapper.dart';
import 'package:photo_app/vision/vision_event.dart';

import 'support/distance_measurement_study.dart';

const _header = VisionEventHeader(
    version: 1, sessionId: 'study', eventSeq: 1, emittedAtMs: 20);
const _standard = {
  'nose': Offset(.50, .22),
  'leftEye': Offset(.47, .18),
  'rightEye': Offset(.53, .19),
  'leftEar': Offset(.44, .21),
  'rightEar': Offset(.56, .21),
  'leftShoulder': Offset(.38, .29),
  'rightShoulder': Offset(.62, .29),
  'leftElbow': Offset(.34, .44),
  'rightElbow': Offset(.66, .44),
  'leftWrist': Offset(.33, .56),
  'rightWrist': Offset(.67, .56),
  'leftHip': Offset(.44, .52),
  'rightHip': Offset(.56, .52),
  'leftKnee': Offset(.43, .68),
  'rightKnee': Offset(.57, .68),
  'leftAnkle': Offset(.42, .84),
  'rightAnkle': Offset(.58, .86),
};

VisionGeometryEvent _geometry({
  int width = 300,
  int height = 400,
  int rotation = 90,
  int id = 1,
  bool mirrored = false,
  VisionAspectRatio aspect = VisionAspectRatio.fourThree,
  VisionRect<double>? content,
  List<double>? matrix,
}) {
  final swapsAxes = rotation == 90 || rotation == 270;
  final uprightWidth = (matrix?.isNotEmpty == true && matrix![0] != 0)
      ? matrix[0].abs().round()
      : width;
  final uprightHeight = (matrix?.isNotEmpty == true && matrix![4] != 0)
      ? matrix[4].abs().round()
      : height;
  return VisionGeometryEvent(
    _header,
    geometryId: id,
    lens: mirrored ? VisionLens.front : VisionLens.back,
    aspectRatio: aspect,
    analysisSizePx: const VisionPixelSize(2048, 2048),
    analysisCropPx: VisionRect(
        12,
        20,
        12 + (swapsAxes ? uprightHeight : uprightWidth),
        20 + (swapsAxes ? uprightWidth : uprightHeight)),
    rotationDegrees: rotation,
    space: VisionCoordinateSpace.uprightCropNormalized,
    previewMirrored: mirrored,
    previewSizePx: VisionPixelSize(width, height),
    contentRectPx:
        content ?? VisionRect(0, 0, width.toDouble(), height.toDouble()),
    toPreviewPx: matrix ??
        [
          (mirrored ? -width : width).toDouble(),
          0,
          mirrored ? width.toDouble() : 0,
          0,
          height.toDouble(),
          0,
          0,
          0,
          1,
        ],
  );
}

HeightStudy _measure(
  Map<String, Offset> landmarks, {
  VisionGeometryEvent? geometry,
  bool missingGeometry = false,
  Size? logical,
  double dpr = 1,
  bool fresh = true,
  String session = 'study',
  int geometryId = 1,
  int subjects = 1,
  Set<String> invalid = const {},
  Map<String, double> confidence = const {},
  List<String>? qualityFlags,
}) {
  final g = geometry ?? _geometry();
  final actualGeometry = missingGeometry ? null : g;
  final actualLogical = logical ??
      Size(g.previewSizePx.width / dpr, g.previewSizePx.height / dpr);
  final raw = VisionResultEvent(
    _header,
    geometryId: geometryId,
    frameId: 1,
    frameReceivedAtMs: 10,
    completedAtMs: 20,
    status: VisionResultStatus.ok,
    subjects: [
      for (var i = 0; i < subjects; i++)
        VisionSubject(
            subjectId: 'fixture-$i',
            qualityFlags: qualityFlags,
            keypoints: [
              for (final entry in landmarks.entries)
                VisionKeypoint(
                  name: entry.key,
                  valid: !invalid.contains(entry.key),
                  position: VisionPoint(entry.value.dx, entry.value.dy),
                  confidence: confidence[entry.key],
                ),
            ]),
    ],
  );
  final study = studyHeight(
    raw: raw,
    geometry: actualGeometry,
    currentSession: session,
    fresh: fresh,
    logicalSize: actualLogical,
    dpr: dpr,
  );
  final diagnostic = const PoseValidityEvaluator().evaluate(
      result: raw,
      geometry: actualGeometry,
      sessionId: session,
      fresh: fresh,
      measureDistance: true);
  expect(diagnostic.toJson(), study.pose.toJson());
  if (logical == null) {
    final measurement = diagnostic.distanceMeasurement;
    expect(measurement?.faceCount ?? 0, study.faceCount);
    final actual = [
      measurement?.a.ratio,
      measurement?.b.ratio,
      measurement?.c.ratio
    ];
    final expected = _spans(study);
    for (var i = 0; i < actual.length; i++) {
      final ratio = expected[i]?.ratio;
      expect(actual[i], ratio == null ? isNull : closeTo(ratio, 1e-9));
    }
  }
  return study;
}

Map<String, Offset> _transform(Offset Function(Offset) change) =>
    _standard.map((name, point) => MapEntry(name, change(point)));

List<HeightSpan?> _spans(HeightStudy study) =>
    [study.allPoints, study.faceToLowAnkle, study.medianToMeanAnkle];

void _check(HeightStudy study, List<double?> expected) {
  final spans = _spans(study);
  for (var i = 0; i < expected.length; i++) {
    final ratio = expected[i];
    expect(spans[i]?.ratio, ratio == null ? isNull : closeTo(ratio, 1e-9),
        reason: 'candidate ${'ABC'[i]}');
  }
}

void _record(String label, HeightStudy study) {
  String fmt(HeightSpan? span) => span == null
      ? '—'
      : '${span.upper.toStringAsFixed(1)}–${span.lower.toStringAsFixed(1)}:'
          '${(span.ratio * 100).toStringAsFixed(2)}%';
  // Only synthetic measurement summaries are emitted by this checked-in test.
  // ignore: avoid_print
  print('STUDY $label | ${_spans(study).map(fmt).join(' | ')} | '
      '${study.pose.state.name}/${study.veto?.name ?? "-"} '
      '${study.faceCount}/${study.ankleCount}');
}

void main() {
  test('standing ratios scale with the subject and survive translation', () {
    const center = Offset(.5, .5);
    const baseline = [.68, .68, .64];
    for (final (label, sample, scale) in [
      ('standing', _standard, 1.0),
      ('smaller', _transform((p) => center + (p - center) * .6), .6),
      ('larger', _transform((p) => center + (p - center) * 1.2), 1.2),
      ('shift Y', _transform((p) => p + const Offset(0, .08)), 1.0),
      ('shift X', _transform((p) => p + const Offset(.12, 0)), 1.0),
    ]) {
      final study = _measure(sample);
      _check(study, baseline.map((value) => value * scale).toList());
      expect(study.pose.canAssessFullBody, isTrue);
      _record(label, study);
    }
  });

  test('arms change the all-points span and can change a fixture decision', () {
    // Synthetic comparison interval only. No product threshold is implied.
    final interval = ShotDistanceTarget(minimumRatio: .50, maximumRatio: .75);
    for (final (label, changes, expectedA) in [
      ('arms down', <String, Offset>{}, .68),
      ('one arm up', {'leftWrist': const Offset(.35, .06)}, .80),
      (
        'two arms up',
        {
          'leftElbow': const Offset(.31, .15),
          'rightElbow': const Offset(.69, .16),
          'leftWrist': const Offset(.27, .05),
          'rightWrist': const Offset(.73, .04),
        },
        .82
      ),
      (
        'arms wide',
        {
          'leftElbow': const Offset(.25, .30),
          'rightElbow': const Offset(.75, .30),
          'leftWrist': const Offset(.12, .31),
          'rightWrist': const Offset(.88, .31),
        },
        .68
      ),
      ('wrist outlier', {'rightWrist': const Offset(.67, .03)}, .83),
    ]) {
      final study = _measure({..._standard, ...changes});
      _check(study, [expectedA, .68, .64]);
      _record(label, study);
      final actions = _spans(study)
          .map((span) => decideShotDistance(
              evidence: ShotDistanceEvidence.available,
              target: interval,
              heightRatio: span?.ratio))
          .toList();
      expect(actions, [
        expectedA > .75
            ? ShotActionResult.moveFarther
            : ShotActionResult.distanceSatisfied,
        ShotActionResult.distanceSatisfied,
        ShotActionResult.distanceSatisfied,
      ]);
    }
  });

  test('face minima, even medians and the bilateral ankle mean differ', () {
    final fewerFace = {..._standard}..remove('leftEye');
    for (final (label, sample, expected) in [
      (
        'chin down',
        {
          ..._standard,
          for (final name in faceNames)
            name: _standard[name]! + const Offset(0, .04),
        },
        [.64, .64, .60]
      ),
      (
        'ankle asymmetry',
        {
          ..._standard,
          'leftAnkle': const Offset(.42, .78),
          'rightAnkle': const Offset(.58, .90),
        },
        [.72, .72, .63]
      ),
      (
        'one face point higher',
        {
          ..._standard,
          'leftEye': const Offset(.47, .15),
        },
        [.71, .71, .64]
      ),
      ('four face points', fewerFace, [.67, .67, .64]),
    ]) {
      final study = _measure(sample);
      _check(study, expected);
      _record(label, study);
    }
  });

  test('side pose, leaning, kneeling and sitting change vertical occupancy',
      () {
    for (final (label, sample, expected) in [
      (
        'side profile',
        _transform((p) => Offset(.5 + (p.dx - .5) * .45, p.dy)),
        [.68, .68, .64]
      ),
      (
        'leaning',
        {
          ..._standard,
          for (final name in faceNames)
            name: _standard[name]! + const Offset(.15, .10),
          'leftShoulder': const Offset(.48, .34),
          'rightShoulder': const Offset(.72, .34),
        },
        [.58, .58, .54]
      ),
      (
        'kneeling',
        {
          ..._standard,
          'leftKnee': const Offset(.40, .63),
          'rightKnee': const Offset(.60, .64),
          'leftAnkle': const Offset(.33, .69),
          'rightAnkle': const Offset(.67, .71),
        },
        [.53, .53, .49]
      ),
      (
        'sitting',
        {
          ..._standard,
          'leftKnee': const Offset(.31, .54),
          'rightKnee': const Offset(.69, .55),
          'leftAnkle': const Offset(.30, .74),
          'rightAnkle': const Offset(.70, .76),
        },
        [.58, .58, .54]
      ),
    ]) {
      final study = _measure(sample);
      _check(study, expected);
      _record(label, study);
    }
  });

  test('equivalent compositions survive mirror, DPR, offset and rotation', () {
    for (final (label, geometry, dpr) in [
      ('front mirror', _geometry(mirrored: true), 1.0),
      ('DPR 2.5', _geometry(width: 750, height: 1000), 2.5),
      (
        'offset letterbox',
        _geometry(
          width: 340,
          height: 480,
          content: const VisionRect(20, 40, 320, 440),
          matrix: [300, 0, 20, 0, 400, 40, 0, 0, 1],
        ),
        1.0
      ),
      (
        'square equivalent',
        _geometry(width: 400, height: 400, aspect: VisionAspectRatio.square),
        1.0
      ),
      (
        '16:9 equivalent',
        _geometry(
            width: 576, height: 324, aspect: VisionAspectRatio.sixteenNine),
        1.0
      ),
      (
        'landscape upright',
        _geometry(width: 400, height: 300, rotation: 0),
        1.0
      ),
      ('portrait 90 upright', _geometry(rotation: 90), 1.0),
    ]) {
      final study = _measure(_standard, geometry: geometry, dpr: dpr);
      _check(study, [.68, .68, .64]);
      _record(label, study);
    }
    final bars = _measure(_standard,
        geometry: _geometry(
          width: 340,
          height: 480,
          content: const VisionRect(20, 40, 320, 440),
          matrix: [300, 0, 20, 0, 400, 40, 0, 0, 1],
        ));
    expect(bars.visible, const Rect.fromLTWH(20, 40, 300, 400));
    expect(bars.faceToLowAnkle!.upper, closeTo(112, 1e-9));
    final back =
        VisionCoordinateMapper.create(_geometry(), const Size(300, 400), 1)!;
    final front = VisionCoordinateMapper.create(
        _geometry(mirrored: true), const Size(300, 400), 1)!;
    expect(back.point(.25, .5), const Offset(75, 200));
    expect(front.point(.25, .5), const Offset(225, 200));
  });

  test('cropping can change composition or remove the measurement endpoints',
      () {
    final square = _measure(_standard,
        geometry: _geometry(
            height: 300,
            aspect: VisionAspectRatio.square,
            matrix: [300, 0, 0, 0, 400, -50, 0, 0, 1]));
    _check(square, [.68 * 4 / 3, .68 * 4 / 3, .64 * 4 / 3]);
    _record('square center crop', square);
    final clipped = _measure(_standard,
        geometry: _geometry(
            width: 432,
            height: 243,
            rotation: 0,
            aspect: VisionAspectRatio.sixteenNine,
            matrix: [432, 0, 0, 0, 576, -166.5, 0, 0, 1]));
    expect(clipped.ankleCount, 0);
    expect(clipped.pose.canAssessFullBody, isFalse);
    expect(clipped.pose.reasons, contains(PoseValidityReason.outsidePreview));
    expect(clipped.allPoints, isNotNull);
    expect(clipped.faceToLowAnkle, isNull);
    expect(clipped.medianToMeanAnkle, isNull);
    _record('16:9 center crop', clipped);
  });

  test('unusable frame or transform does not produce a measurement', () {
    for (final (label, study, reason) in [
      ('empty', _measure(_standard, subjects: 0), PoseValidityReason.noSubject),
      (
        'multiple',
        _measure(_standard, subjects: 2),
        PoseValidityReason.multipleSubjects
      ),
      (
        'stale',
        _measure(_standard, fresh: false),
        PoseValidityReason.staleResult
      ),
      (
        'session mismatch',
        _measure(_standard, session: 'old'),
        PoseValidityReason.geometryMismatch
      ),
      (
        'geometry mismatch',
        _measure(_standard, geometryId: 2),
        PoseValidityReason.geometryMismatch
      ),
      (
        'missing geometry',
        _measure(_standard, missingGeometry: true),
        PoseValidityReason.geometryMismatch
      ),
      (
        'missing matrix',
        _measure(_standard, geometry: _geometry(matrix: [])),
        PoseValidityReason.invalidGeometry
      ),
      (
        'singular matrix',
        _measure(_standard,
            geometry: _geometry(matrix: [1, 0, 0, 0, 0, 0, 0, 0, 1])),
        PoseValidityReason.invalidGeometry
      ),
    ]) {
      _check(study, [null, null, null]);
      expect(study.pose.reasons, contains(reason), reason: label);
    }
    _check(_measure(_standard, logical: const Size(300, 399), dpr: 2),
        [null, null, null]);
  });

  test('partial and invalid points may give an all-points number only', () {
    for (final (label, study, faces, ankles) in [
      (
        'upper body',
        _measure({..._standard}..removeWhere(
            (name, _) => name.endsWith('Knee') || name.endsWith('Ankle'))),
        5,
        0
      ),
      (
        'lower body',
        _measure({..._standard}..removeWhere((name, _) =>
            !(name.endsWith('Hip') ||
                name.endsWith('Knee') ||
                name.endsWith('Ankle')))),
        0,
        2
      ),
      (
        'face missing',
        _measure(
            {..._standard}..removeWhere((name, _) => faceNames.contains(name))),
        0,
        2
      ),
      ('one invalid ankle', _measure(_standard, invalid: {'leftAnkle'}), 5, 1),
      (
        'both invalid ankles',
        _measure(_standard, invalid: {'leftAnkle', 'rightAnkle'}),
        5,
        0
      ),
      (
        'nonfinite and outside',
        _measure({
          ..._standard,
          'nose': const Offset(double.nan, .2),
          'leftEye': const Offset(.4, double.infinity),
          'rightEye': const Offset(.5, 1),
          'leftAnkle': const Offset(-.01, .8),
        }),
        2,
        1
      ),
      (
        'optional confidence',
        _measure(_standard, confidence: {
          'leftEye': .49,
          'rightEye': double.nan,
          'leftAnkle': 1.1,
          'rightAnkle': .5
        }),
        3,
        1
      ),
    ]) {
      expect(study.faceCount, faces, reason: label);
      expect(study.ankleCount, ankles, reason: label);
      expect(study.allPoints, isNotNull, reason: label);
      expect(study.faceToLowAnkle, isNull, reason: label);
      expect(study.medianToMeanAnkle, isNull, reason: label);
      expect(study.pose.canAssessFullBody, isFalse, reason: label);
      _record(label, study);
    }
  });

  test('geometry vetoes and crop warnings are distinct from finite spans', () {
    final inverted = _measure(_transform((p) => Offset(p.dx, 1 - p.dy)));
    _check(inverted, [.68, null, null]);
    expect(inverted.veto, GuidanceAdmissionReason.invertedTorsoAndLegs);
    _record('inverted', inverted);
    final falseFace = _measure({
      ..._standard,
      for (final name in faceNames) name: Offset(_standard[name]!.dx, .43),
    });
    expect(falseFace.veto, GuidanceAdmissionReason.faceInTorsoBand);
    expect(falseFace.faceToLowAnkle, isNotNull);
    _record('face in torso', falseFace);
    final truncated = _measure(_standard, qualityFlags: ['truncatedByCrop']);
    _check(truncated, [.68, .68, .64]);
    expect(truncated.pose.canAssessFullBody, isFalse);
    _record('reported crop', truncated);
    final farSide = _measure(_transform(
        (p) => const Offset(.965, .5) + (p - const Offset(.5, .5)) * .18));
    expect(farSide.pose.canAssessFullBody, isFalse);
    expect(farSide.faceToLowAnkle, isNotNull);
    _record('far and near side', farSide);
    final tilt = 40 * math.pi / 180;
    final tiltedSide = _measure(_transform((p) {
      final x = (p.dx - .5) * 300 * .29;
      final y = (p.dy - .29) * 400 * .29;
      return Offset(.90 + (x * math.cos(tilt) - y * math.sin(tilt)) / 300,
          .29 + (x * math.sin(tilt) + y * math.cos(tilt)) / 400);
    }));
    expect(tiltedSide.veto, GuidanceAdmissionReason.compactTiltedSidePose);
    expect(tiltedSide.faceToLowAnkle, isNotNull);
    _record('compact tilted side', tiltedSide);
    expect(GuidanceAdmission.formalEnabled, isFalse);
  });
}
