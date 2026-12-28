import 'package:flutter_test/flutter_test.dart';
import 'package:photo_app/vision/pose_validity.dart';
import 'package:photo_app/vision/vision_event.dart';

// Synthetic anatomical layouts for the policy. These are not model outputs.
const _standing = <String, (double, double)>{
  'nose': (.50, .21),
  'leftEye': (.48, .20),
  'rightEye': (.52, .20),
  'leftEar': (.46, .22),
  'rightEar': (.54, .22),
  'leftShoulder': (.40, .34),
  'rightShoulder': (.60, .34),
  'leftElbow': (.36, .46),
  'rightElbow': (.64, .46),
  'leftWrist': (.36, .55),
  'rightWrist': (.64, .55),
  'leftHip': (.44, .55),
  'rightHip': (.56, .55),
  'leftKnee': (.43, .70),
  'rightKnee': (.57, .70),
  'leftAnkle': (.42, .87),
  'rightAnkle': (.58, .87),
};

VisionEventHeader _header(String session) => VisionEventHeader(
    version: 1, sessionId: session, eventSeq: 1, emittedAtMs: 140);

VisionGeometryEvent _geometry({
  int width = 480,
  int height = 640,
  int rotation = 0,
  VisionAspectRatio ratio = VisionAspectRatio.fourThree,
  bool mirrored = false,
  VisionRect<double>? visible,
}) {
  final swap = rotation == 90 || rotation == 270;
  final sourceWidth = swap ? height : width,
      sourceHeight = swap ? width : height;
  return VisionGeometryEvent(_header('s'),
      geometryId: 1,
      lens: mirrored ? VisionLens.front : VisionLens.back,
      aspectRatio: ratio,
      analysisSizePx: VisionPixelSize(sourceWidth, sourceHeight),
      analysisCropPx: VisionRect(0, 0, sourceWidth, sourceHeight),
      rotationDegrees: rotation,
      space: VisionCoordinateSpace.uprightCropNormalized,
      previewMirrored: mirrored,
      previewSizePx: VisionPixelSize(width, height),
      contentRectPx:
          visible ?? VisionRect(0, 0, width.toDouble(), height.toDouble()),
      toPreviewPx: [
        mirrored ? -width.toDouble() : width.toDouble(),
        0,
        mirrored ? width.toDouble() : 0,
        0,
        height.toDouble(),
        0,
        0,
        0,
        1,
      ]);
}

VisionResultEvent _result(
  Map<String, (double, double)> points, {
  String session = 's',
  int geometry = 1,
  bool none = false,
  Set<String> low = const {},
  Set<String> invalid = const {},
  List<String>? flags,
}) =>
    VisionResultEvent(_header(session),
        geometryId: geometry,
        frameId: 10,
        frameReceivedAtMs: 100,
        completedAtMs: 138,
        status: VisionResultStatus.ok,
        subjects: none
            ? []
            : [
                VisionSubject(
                    subjectId: 'subject',
                    qualityFlags: flags,
                    keypoints: [
                      for (final entry in points.entries)
                        VisionKeypoint(
                            name: entry.key,
                            valid: !invalid.contains(entry.key),
                            position: invalid.contains(entry.key)
                                ? null
                                : VisionPoint(entry.value.$1, entry.value.$2),
                            confidence: low.contains(entry.key) ? .2 : null),
                    ])
              ]);

PoseValidity _evaluate(VisionResultEvent? result,
        {VisionGeometryEvent? geometry,
        bool fresh = true,
        PoseValidityRules rules = const PoseValidityRules()}) =>
    PoseValidityEvaluator(rules: rules).evaluate(
        result: result,
        geometry: geometry ?? _geometry(),
        sessionId: 's',
        fresh: fresh);

void main() {
  test('full body remains a candidate for standing, arms up and crossed legs',
      () {
    for (final points in [
      _standing,
      {
        ..._standing,
        'leftElbow': (.35, .20),
        'rightElbow': (.65, .20),
        'leftWrist': (.39, .10),
        'rightWrist': (.61, .10)
      },
      {
        ..._standing,
        'leftKnee': (.51, .70),
        'rightKnee': (.50, .70),
        'leftAnkle': (.56, .87),
        'rightAnkle': (.44, .87)
      },
    ]) {
      final result = _evaluate(_result(points));
      expect(result.state, PoseValidityState.fullBodyCandidate);
      expect(result.canGuidePosition, isTrue);
      expect(result.canAssessFullBody, isTrue);
    }
  });

  test('seated, bending and side-on bodies are not forced into vertical order',
      () {
    final seated = {
      ..._standing,
      'leftHip': (.44, .61),
      'rightHip': (.56, .61),
      'leftKnee': (.24, .61),
      'rightKnee': (.71, .62)
    };
    final side = {
      for (final entry in _standing.entries)
        entry.key: (.50 + (entry.value.$1 - .50) * .08, entry.value.$2)
    };
    final bent = {
      ..._standing,
      'nose': (.25, .54),
      'leftShoulder': (.32, .47),
      'rightShoulder': (.42, .49)
    };
    for (final points in [seated, side, bent]) {
      final value = _evaluate(_result(points));
      expect(value.canGuidePosition, isTrue, reason: value.toJson().toString());
    }
  });

  test('normal half body and cropped selfie can guide position only', () {
    final upper = {..._standing}
      ..removeWhere((key, _) => key.endsWith('Knee') || key.endsWith('Ankle'));
    final values = [
      _evaluate(_result(upper)),
      _evaluate(_result({...upper, 'leftWrist': (-.02, .55)},
          flags: ['truncatedByCrop'])),
    ];
    for (final result in values) {
      expect(result.state, PoseValidityState.upperBodyUsable);
      expect(result.canGuidePosition, isTrue);
      expect(result.canAssessFullBody, isFalse);
    }
    expect(
        values.last.reasons,
        containsAll([
          PoseValidityReason.cropReported,
          PoseValidityReason.outsideAnalysisCrop
        ]));
  });

  test('foreshortened legs can preserve usable upper-body evidence', () {
    final points = {
      ..._standing,
      'leftKnee': (.44, .57),
      'rightKnee': (.56, .57)
    };
    final value = _evaluate(_result(points));
    expect(value.state, PoseValidityState.upperBodyUsable);
    expect(value.reasons, contains(PoseValidityReason.compressedLegChains));
    expect(value.canGuidePosition, isTrue);
    expect(value.canAssessFullBody, isFalse);
  });

  test('coherent distant subject is not rejected for small footprint alone',
      () {
    final small = {
      for (final e in _standing.entries)
        e.key: (.50 + (e.value.$1 - .50) * .04, .50 + (e.value.$2 - .50) * .04)
    };
    final value = _evaluate(_result(small));
    expect(value.state, PoseValidityState.fullBodyCandidate);
    expect(value.reasons, contains(PoseValidityReason.smallFootprint));
  });

  test(
      'visible preview inset and frame edge affect completeness, not torso evidence',
      () {
    final edge = _evaluate(_result({..._standing, 'leftAnkle': (.42, .99)}));
    expect(edge.state, PoseValidityState.upperBodyUsable);
    expect(edge.reasons, contains(PoseValidityReason.coreNearPreviewEdge));
    final clipped = _evaluate(_result(_standing),
        geometry: _geometry(visible: const VisionRect(0, 0, 480, 525)));
    expect(clipped.state, PoseValidityState.upperBodyUsable);
    expect(clipped.reasons, contains(PoseValidityReason.outsidePreview));
  });

  for (final (ratio, width, height) in [
    (VisionAspectRatio.fourThree, 480, 640),
    (VisionAspectRatio.square, 480, 480),
    (VisionAspectRatio.sixteenNine, 360, 640),
  ]) {
    test('mirrored portrait and landscape retain anatomy in ${ratio.name}', () {
      for (final (w, h, rotation) in [
        (width, height, 90),
        (height, width, 0)
      ]) {
        final front = _evaluate(_result(_standing),
            geometry: _geometry(
                width: w,
                height: h,
                rotation: rotation,
                ratio: ratio,
                mirrored: true));
        final back = _evaluate(_result(_standing),
            geometry: _geometry(
                width: w, height: h, rotation: rotation, ratio: ratio));
        expect(front.state, PoseValidityState.fullBodyCandidate);
        expect(front.toJson(), back.toJson());
      }
    });
  }

  test('normal hip-to-foot evidence alone does not establish an upper body',
      () {
    final feet = {'leftAnkle': (.4, .8), 'rightAnkle': (.6, .8)};
    final legs = {..._standing}..removeWhere((key, _) =>
        !(key.endsWith('Hip') ||
            key.endsWith('Knee') ||
            key.endsWith('Ankle')));
    expect(
        _evaluate(_result(feet)).state, PoseValidityState.insufficientEvidence);
    final partial = _evaluate(_result(legs));
    expect(partial.state, PoseValidityState.partialBody);
    expect(partial.canGuidePosition, isFalse);
  });

  test(
      'synthetic clustered 17 valid points and collapsed long segments are suspicious',
      () {
    final clustered = {
      for (final e in _standing.keys.indexed)
        e.$2: (.20 + (e.$1 % 3) * .0001, .70 + (e.$1 % 4) * .0001)
    };
    final fused = {
      ..._standing,
      'leftHip': (.40, .340001),
      'rightHip': (.60, .340001),
      'leftElbow': (.40, .34),
      'rightElbow': (.60, .34)
    };
    for (final points in [clustered, fused]) {
      final value = _evaluate(_result(points));
      expect(value.visiblePoints, 17);
      expect(value.state, PoseValidityState.possibleInvalidPose);
      expect(value.reasons, contains(PoseValidityReason.collapsedSegments));
      expect(value.canGuidePosition, isFalse);
    }
  });

  test('missing, optional low confidence and nonfinite input remain distinct',
      () {
    final value = _evaluate(_result(
        {..._standing, 'leftEar': (double.nan, .22)},
        low: {'leftAnkle'}, invalid: {'leftWrist'}));
    expect(value.state, PoseValidityState.upperBodyUsable);
    expect(
        value.reasons,
        containsAll([
          PoseValidityReason.invalidPoint,
          PoseValidityReason.invalidModelPoints,
          PoseValidityReason.lowPointConfidence
        ]));
    final malformed = _evaluate(_result({'nose': (double.infinity, .25)}));
    expect(malformed.state, PoseValidityState.insufficientEvidence);
    expect(malformed.visiblePoints, 0);
    expect(
        _evaluate(_result({}, none: true)).state, PoseValidityState.noSubject);
  });

  test(
      'aspect-aware distances distinguish the same horizontal and vertical delta',
      () {
    final physicalRule = const PoseValidityRules(minSegmentPixels: 5);
    final shortTorso = {
      ..._standing,
      'leftShoulder': (.35, .35),
      'leftHip': (.36, .35),
      'rightShoulder': (.55, .35),
      'rightHip': (.56, .35)
    };
    final wide = _evaluate(_result(shortTorso),
        geometry: _geometry(width: 640, height: 360), rules: physicalRule);
    final tall = _evaluate(_result(shortTorso),
        geometry: _geometry(width: 360, height: 640), rules: physicalRule);
    expect(wide.reasons, contains(PoseValidityReason.disproportionateTorso));
    expect(tall.reasons, contains(PoseValidityReason.disproportionateTorso));
    // Horizontal distance differs in pixels. A rule with relative torso scale
    // disabled isolates the 5px measurement across the two images.
    const isolated = PoseValidityRules(
        minSegmentPixels: 5, minTorsoToSpan: 0, segmentScaleFraction: 0);
    expect(
        _evaluate(_result(shortTorso),
                geometry: _geometry(width: 640, height: 360), rules: isolated)
            .canGuidePosition,
        true);
    expect(
        _evaluate(_result(shortTorso),
                geometry: _geometry(width: 360, height: 640), rules: isolated)
            .canGuidePosition,
        false);
  });

  test(
      'stale session, geometry and deadline are inadmissible and recovery is independent',
      () {
    final valid = _result(_standing);
    for (final value in [
      _evaluate(_result(_standing, session: 'previous')),
      _evaluate(_result(_standing, geometry: 2)),
      _evaluate(valid, fresh: false),
      _evaluate(null),
    ]) {
      expect(value.state, PoseValidityState.insufficientEvidence);
      expect(value.canGuidePosition, false);
    }
    expect(_evaluate(valid, fresh: false).reasons,
        {PoseValidityReason.staleResult});
    expect(_evaluate(valid).state, PoseValidityState.fullBodyCandidate);
  });
}
