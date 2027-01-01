import 'dart:math' as math;
import 'dart:ui';

import 'vision_coordinate_mapper.dart';
import 'vision_distance_measurement.dart';
import 'vision_event.dart';

enum PoseValidityState {
  noSubject,
  insufficientEvidence,
  possibleInvalidPose,
  partialBody,
  upperBodyUsable,
  fullBodyCandidate,
}

enum PoseValidityReason {
  noResult,
  noSubject,
  staleResult,
  geometryMismatch,
  multipleSubjects,
  invalidGeometry,
  invalidPoint,
  invalidModelPoints,
  lowPointConfidence,
  outsideAnalysisCrop,
  outsidePreview,
  cropReported,
  smallFootprint,
  collapsedSegments,
  disproportionateTorso,
  compressedLegChains,
  missingReliableTorso,
  limitedLocalEvidence,
  incompleteBodyLandmarks,
  coreNearPreviewEdge,
}

/// Starting heuristics for guidance only. Distances use pixels in the upright
/// analysis crop. Ratios are relative to that crop or to the pose itself.
class PoseValidityRules {
  const PoseValidityRules({
    this.minOptionalConfidence = .5,
    this.smallFootprintFraction = .075,
    this.segmentScaleFraction = .035,
    this.minSegmentPixels = 1.0,
    this.minCollapsedSegments = 3,
    this.minTorsoToSpan = .08,
    this.minLegSegmentBalance = .16,
    this.previewEdgeFraction = .02,
  });

  final double minOptionalConfidence, smallFootprintFraction;
  final double segmentScaleFraction, minSegmentPixels, minTorsoToSpan;
  final int minCollapsedSegments;
  final double minLegSegmentBalance, previewEdgeFraction;
}

class PoseValidity {
  PoseValidity._(
      this.state, Set<PoseValidityReason> reasons, this.visiblePoints,
      [this.torsoAnchor, this.guidanceGeometry, this.distanceMeasurement])
      : reasons = Set.unmodifiable(reasons);

  final PoseValidityState state;
  final Set<PoseValidityReason> reasons;
  final int? visiblePoints;
  // Upright crop coordinates in units of its short side. Used only for
  // comparing eligible raw observations within the same preview geometry.
  final ({double x, double y, double scale})? torsoAnchor;
  final GuidanceGeometryEvidence? guidanceGeometry;
  final VisionDistanceMeasurement? distanceMeasurement;

  bool get canGuidePosition =>
      state == PoseValidityState.upperBodyUsable ||
      state == PoseValidityState.fullBodyCandidate;
  bool get canAssessFullBody => state == PoseValidityState.fullBodyCandidate;

  Map<String, Object?> toJson() => {
        'state': state.name,
        'reasons': reasons.map((reason) => reason.name).toList(),
        'visiblePoints': visiblePoints,
        'canGuidePosition': canGuidePosition,
        'canAssessFullBody': canAssessFullBody,
        if (guidanceGeometry case final geometry?)
          'guidanceGeometry': geometry.toJson(),
      };
}

/// Measured from the same usable RAW points as the pose verdict, in the
/// unmirrored upright analysis crop.
class GuidanceGeometryEvidence {
  GuidanceGeometryEvidence({
    required this.torsoTiltDegrees,
    required this.shoulderSideMarginFraction,
    required this.spanToCropShortSide,
    required this.torsoSignedVertical,
    required this.leftTorsoSignedVertical,
    required this.rightTorsoSignedVertical,
    required this.hipToAnkleSignedVertical,
    required this.torsoHalfWidthRatio,
    required Map<String, ({double along, double lateral})> faceProjections,
  }) : faceProjections = Map.unmodifiable(faceProjections);

  final double torsoTiltDegrees,
      shoulderSideMarginFraction,
      spanToCropShortSide;
  final double? torsoSignedVertical,
      leftTorsoSignedVertical,
      rightTorsoSignedVertical,
      hipToAnkleSignedVertical,
      torsoHalfWidthRatio;
  final Map<String, ({double along, double lateral})> faceProjections;

  Map<String, Object?> toJson() => {
        'torsoTiltDegrees': torsoTiltDegrees,
        'shoulderSideMarginFraction': shoulderSideMarginFraction,
        'spanToCropShortSide': spanToCropShortSide,
        'torsoSignedVertical': torsoSignedVertical,
        'leftTorsoSignedVertical': leftTorsoSignedVertical,
        'rightTorsoSignedVertical': rightTorsoSignedVertical,
        'hipToAnkleSignedVertical': hipToAnkleSignedVertical,
        'torsoHalfWidthRatio': torsoHalfWidthRatio,
        'faceProjections': {
          for (final entry in faceProjections.entries)
            entry.key: {
              'along': entry.value.along,
              'lateral': entry.value.lateral
            },
        },
      };
}

/// Evaluates a single admitted raw result. The caller supplies its current
/// session and freshness. No existing painter or EMA reads this verdict.
class PoseValidityEvaluator {
  const PoseValidityEvaluator({this.rules = const PoseValidityRules()});

  final PoseValidityRules rules;

  static const _face = ['nose', 'leftEye', 'rightEye', 'leftEar', 'rightEar'];
  static const _torso = [
    'leftShoulder',
    'rightShoulder',
    'leftHip',
    'rightHip'
  ];
  static const _legs = ['leftKnee', 'rightKnee', 'leftAnkle', 'rightAnkle'];
  static const _arms = ['leftElbow', 'rightElbow', 'leftWrist', 'rightWrist'];
  static const _longSegments = [
    ('leftShoulder', 'leftHip'),
    ('rightShoulder', 'rightHip'),
    ('leftShoulder', 'leftElbow'),
    ('rightShoulder', 'rightElbow'),
    ('leftElbow', 'leftWrist'),
    ('rightElbow', 'rightWrist'),
    ('leftHip', 'leftKnee'),
    ('rightHip', 'rightKnee'),
    ('leftKnee', 'leftAnkle'),
    ('rightKnee', 'rightAnkle'),
  ];
  static const _known = {..._face, ..._torso, ..._legs, ..._arms};

  PoseValidity evaluate({
    required VisionResultEvent? result,
    required VisionGeometryEvent? geometry,
    required String? sessionId,
    required bool fresh,
    bool measureDistance = false,
  }) {
    PoseValidity unavailable(PoseValidityReason reason) =>
        PoseValidity._(PoseValidityState.insufficientEvidence, {reason}, null);

    if (result == null) return unavailable(PoseValidityReason.noResult);
    if (!fresh) return unavailable(PoseValidityReason.staleResult);
    if (geometry == null ||
        sessionId == null ||
        result.header.sessionId != sessionId ||
        geometry.header.sessionId != sessionId ||
        result.geometryId != geometry.geometryId) {
      return unavailable(PoseValidityReason.geometryMismatch);
    }
    final subjects = result.subjects;
    if (subjects == null ||
        (result.status != VisionResultStatus.ok &&
            result.status != VisionResultStatus.partial)) {
      return unavailable(PoseValidityReason.noResult);
    }
    if (subjects.isEmpty) {
      return PoseValidity._(
          PoseValidityState.noSubject, {PoseValidityReason.noSubject}, 0);
    }
    if (subjects.length != 1) {
      return unavailable(PoseValidityReason.multipleSubjects);
    }

    final crop = geometry.analysisCropPx;
    final width = crop.right - crop.left;
    final height = crop.bottom - crop.top;
    final rotates =
        geometry.rotationDegrees == 90 || geometry.rotationDegrees == 270;
    if (width <= 0 ||
        height <= 0 ||
        crop.left < 0 ||
        crop.top < 0 ||
        crop.right > geometry.analysisSizePx.width ||
        crop.bottom > geometry.analysisSizePx.height ||
        (!rotates &&
            geometry.rotationDegrees != 0 &&
            geometry.rotationDegrees != 180)) {
      return unavailable(PoseValidityReason.invalidGeometry);
    }
    final upright = Size((rotates ? height : width).toDouble(),
        (rotates ? width : height).toDouble());
    final preview = geometry.previewSizePx;
    final mapper = VisionCoordinateMapper.create(
        geometry, Size(preview.width.toDouble(), preview.height.toDouble()), 1);
    if (mapper == null) return unavailable(PoseValidityReason.invalidGeometry);

    final subject = subjects.single;
    final reasons = <PoseValidityReason>{};
    if (subject.qualityFlags?.contains('truncatedByCrop') == true) {
      reasons.add(PoseValidityReason.cropReported);
    }
    final points = <String, Offset>{};
    final projectedY = measureDistance ? <String, double>{} : null;
    var coreNearEdge = false;
    final margin = mapper.visible.shortestSide * rules.previewEdgeFraction;
    for (final key in subject.keypoints) {
      if (!_known.contains(key.name)) continue;
      if (!key.valid) {
        reasons.add(PoseValidityReason.invalidModelPoints);
        continue;
      }
      final position = key.position;
      final confidence = key.confidence;
      if (position == null ||
          !position.x.isFinite ||
          !position.y.isFinite ||
          (confidence != null &&
              (!confidence.isFinite || confidence < 0 || confidence > 1))) {
        reasons.add(PoseValidityReason.invalidPoint);
        continue;
      }
      if (confidence != null && confidence < rules.minOptionalConfidence) {
        reasons.add(PoseValidityReason.lowPointConfidence);
        continue;
      }
      if (position.x < 0 ||
          position.x >= 1 ||
          position.y < 0 ||
          position.y >= 1) {
        reasons.add(PoseValidityReason.outsideAnalysisCrop);
        continue;
      }
      final projected = mapper.point(position.x, position.y);
      if (projected == null || !mapper.visible.contains(projected)) {
        reasons.add(PoseValidityReason.outsidePreview);
        continue;
      }
      points[key.name] =
          Offset(position.x * upright.width, position.y * upright.height);
      projectedY?[key.name] = projected.dy;
      if ((_face.contains(key.name) ||
              _torso.contains(key.name) ||
              key.name.endsWith('Ankle')) &&
          !mapper.visible.deflate(margin).contains(projected)) {
        coreNearEdge = true;
      }
    }
    PoseValidity verdict(PoseValidityState state,
            [({double x, double y, double scale})? anchor,
            GuidanceGeometryEvidence? guidanceGeometry]) =>
        PoseValidity._(
            state,
            reasons,
            points.length,
            anchor,
            guidanceGeometry,
            projectedY == null
                ? null
                : VisionDistanceMeasurement.fromProjection(
                    mapper.visible, projectedY));
    if (coreNearEdge) reasons.add(PoseValidityReason.coreNearPreviewEdge);
    if (points.isEmpty) {
      reasons.add(PoseValidityReason.limitedLocalEvidence);
      return verdict(PoseValidityState.insufficientEvidence);
    }

    var bounds = Rect.fromPoints(points.values.first, points.values.first);
    for (final point in points.values.skip(1)) {
      bounds = bounds.expandToInclude(Rect.fromPoints(point, point));
    }
    final span = Offset(bounds.width, bounds.height).distance;
    final small = span < upright.shortestSide * rules.smallFootprintFraction;
    if (small) reasons.add(PoseValidityReason.smallFootprint);
    double? distance(String a, String b) {
      final x = points[a], y = points[b];
      return x == null || y == null ? null : (x - y).distance;
    }

    final collapseLimit =
        math.max(rules.minSegmentPixels, span * rules.segmentScaleFraction);
    final collapsed = _longSegments
        .where((segment) =>
            (distance(segment.$1, segment.$2) ?? double.infinity) <
            collapseLimit)
        .length;
    final torsoLengths = [
      distance('leftShoulder', 'leftHip'),
      distance('rightShoulder', 'rightHip'),
    ].nonNulls.toList();
    final torso = torsoLengths.isEmpty ? null : torsoLengths.reduce(math.max);
    final disproportionate =
        torso != null && torso < span * rules.minTorsoToSpan;
    if (disproportionate) reasons.add(PoseValidityReason.disproportionateTorso);

    bool compressedLeg(String side) {
      final thigh = distance('${side}Hip', '${side}Knee');
      final shin = distance('${side}Knee', '${side}Ankle');
      return thigh != null &&
          shin != null &&
          math.min(thigh, shin) <
              math.max(thigh, shin) * rules.minLegSegmentBalance;
    }

    final compressedLegs = compressedLeg('left') && compressedLeg('right');
    if (compressedLegs) reasons.add(PoseValidityReason.compressedLegChains);
    if (collapsed >= rules.minCollapsedSegments) {
      reasons.add(PoseValidityReason.collapsedSegments);
      // Size alone is never grounds to reject a distant person. Nor do
      // coincident left/right joints alone reject side-on or crossed poses.
      if (small ||
          disproportionate ||
          (torso != null && torso < collapseLimit)) {
        return verdict(PoseValidityState.possibleInvalidPose);
      }
      return verdict(PoseValidityState.insufficientEvidence);
    }
    if (points.length < 3) {
      reasons.add(PoseValidityReason.limitedLocalEvidence);
      return verdict(PoseValidityState.insufficientEvidence);
    }
    final upperSupport = _face.any(points.containsKey) ||
        _arms.any(points.containsKey) ||
        (points.containsKey('leftShoulder') &&
            points.containsKey('rightShoulder'));
    if (torso == null ||
        torso < collapseLimit ||
        disproportionate ||
        !upperSupport) {
      reasons.add(PoseValidityReason.missingReliableTorso);
      return verdict(PoseValidityState.partialBody);
    }
    final torsoMidpoints = <Offset>[];
    for (final side in ['left', 'right']) {
      final shoulder = points['${side}Shoulder'];
      final hip = points['${side}Hip'];
      if (shoulder != null && hip != null) {
        torsoMidpoints.add((shoulder + hip) / 2);
      }
    }
    final center = torsoMidpoints.reduce((a, b) => a + b) /
        (torsoMidpoints.length * upright.shortestSide);
    final anchor =
        (x: center.dx, y: center.dy, scale: torso / upright.shortestSide);

    GuidanceGeometryEvidence? guidanceGeometry;
    final leftShoulder = points['leftShoulder'];
    final rightShoulder = points['rightShoulder'];
    final leftHip = points['leftHip'];
    final rightHip = points['rightHip'];
    if (leftShoulder != null &&
        rightShoulder != null &&
        leftHip != null &&
        rightHip != null) {
      final shoulder = (leftShoulder + rightShoulder) / 2;
      final hip = (leftHip + rightHip) / 2;
      final axis = hip - shoulder;
      final axisSquared = axis.distanceSquared;
      final leftAnkle = points['leftAnkle'];
      final rightAnkle = points['rightAnkle'];
      double? signedVertical(Offset vector) =>
          vector.distanceSquared == 0 ? null : vector.dy / vector.distance;
      ({double along, double lateral}) project(Offset point) {
        final offset = point - shoulder;
        return (
          along: (offset.dx * axis.dx + offset.dy * axis.dy) / axisSquared,
          lateral:
              (offset.dx * axis.dy - offset.dy * axis.dx).abs() / axisSquared,
        );
      }

      guidanceGeometry = GuidanceGeometryEvidence(
        torsoTiltDegrees:
            math.atan2(axis.dx.abs(), axis.dy.abs()) * 180 / math.pi,
        shoulderSideMarginFraction:
            math.min(shoulder.dx, upright.width - shoulder.dx) / upright.width,
        spanToCropShortSide: span / upright.shortestSide,
        torsoSignedVertical: signedVertical(axis),
        leftTorsoSignedVertical: signedVertical(leftHip - leftShoulder),
        rightTorsoSignedVertical: signedVertical(rightHip - rightShoulder),
        hipToAnkleSignedVertical: leftAnkle == null || rightAnkle == null
            ? null
            : signedVertical((leftAnkle + rightAnkle) / 2 - hip),
        torsoHalfWidthRatio: axisSquared == 0
            ? null
            : math.max((leftShoulder - rightShoulder).distance,
                    (leftHip - rightHip).distance) /
                (2 * axis.distance),
        faceProjections: {
          if (axisSquared > 0)
            for (final name in _face)
              if (points[name] case final point?) name: project(point),
        },
      );
    }

    final faceVisible = _face.any(points.containsKey);
    bool hasLeg(String side) =>
        points.containsKey('${side}Hip') &&
        points.containsKey('${side}Knee') &&
        points.containsKey('${side}Ankle') &&
        distance('${side}Hip', '${side}Knee')! >= collapseLimit &&
        distance('${side}Knee', '${side}Ankle')! >= collapseLimit;
    final coreVisible = faceVisible &&
        points.containsKey('leftAnkle') &&
        points.containsKey('rightAnkle') &&
        (hasLeg('left') || hasLeg('right'));
    final cropUncertain = coreNearEdge ||
        reasons.contains(PoseValidityReason.cropReported) ||
        reasons.contains(PoseValidityReason.outsideAnalysisCrop) ||
        reasons.contains(PoseValidityReason.outsidePreview);
    // Foreshortening in folded legs cannot reliably establish a
    // full-body outline. They can still have usable upper-body evidence.
    if (coreVisible && !cropUncertain && !compressedLegs) {
      return verdict(
          PoseValidityState.fullBodyCandidate, anchor, guidanceGeometry);
    }
    if (!coreVisible) reasons.add(PoseValidityReason.incompleteBodyLandmarks);
    return verdict(PoseValidityState.upperBodyUsable, anchor, guidanceGeometry);
  }
}
