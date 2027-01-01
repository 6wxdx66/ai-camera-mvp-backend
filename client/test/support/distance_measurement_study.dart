// Study helper. The candidates are diagnostic measurements, not UI inputs.
import 'dart:ui';

import 'package:photo_app/vision/guidance_admission.dart';
import 'package:photo_app/vision/pose_validity.dart';
import 'package:photo_app/vision/vision_coordinate_mapper.dart';
import 'package:photo_app/vision/vision_event.dart';

const faceNames = {'nose', 'leftEye', 'rightEye', 'leftEar', 'rightEar'};
typedef HeightSpan = ({double upper, double lower, double ratio});
typedef HeightStudy = ({
  HeightSpan? allPoints,
  HeightSpan? faceToLowAnkle,
  HeightSpan? medianToMeanAnkle,
  int faceCount,
  int ankleCount,
  Rect? visible,
  PoseValidity pose,
  GuidanceAdmissionReason? veto,
});

double _median(List<double> sorted) =>
    (sorted[(sorted.length - 1) ~/ 2] + sorted[sorted.length ~/ 2]) / 2;

HeightStudy studyHeight({
  required VisionResultEvent? raw,
  required VisionGeometryEvent? geometry,
  required String? currentSession,
  required bool fresh,
  required Size logicalSize,
  required double dpr,
}) {
  final pose = const PoseValidityEvaluator().evaluate(
      result: raw, geometry: geometry, sessionId: currentSession, fresh: fresh);
  final veto = GuidanceAdmission.geometryVeto(pose.guidanceGeometry).fullBody;
  final mapper = geometry == null
      ? null
      : VisionCoordinateMapper.create(geometry, logicalSize, dpr);
  final blocked = pose.reasons.any(const {
    PoseValidityReason.staleResult,
    PoseValidityReason.noResult,
    PoseValidityReason.geometryMismatch,
    PoseValidityReason.invalidGeometry,
    PoseValidityReason.multipleSubjects,
    PoseValidityReason.noSubject,
  }.contains);
  final points = <String, double>{};
  if (!blocked && mapper != null) {
    // Mirror the W05 point screen for the projection experiment. W05 keeps
    // analysis-space offsets internally and does not expose its point list.
    for (final point in raw!.subjects!.single.keypoints) {
      final uv = point.position;
      final confidence = point.confidence;
      if (!VisionDebugPoints.names.contains(point.name) ||
          !point.valid ||
          uv == null ||
          !uv.x.isFinite ||
          !uv.y.isFinite ||
          uv.x < 0 ||
          uv.x >= 1 ||
          uv.y < 0 ||
          uv.y >= 1 ||
          (confidence != null &&
              (!confidence.isFinite ||
                  confidence <
                      const PoseValidityRules().minOptionalConfidence ||
                  confidence > 1))) {
        continue;
      }
      final xy = mapper.point(uv.x, uv.y);
      if (xy != null && mapper.visible.contains(xy)) points[point.name] = xy.dy;
    }
  }

  HeightSpan? span(double upper, double lower) {
    if (lower <= upper) return null;
    return (
      upper: upper,
      lower: lower,
      ratio: (lower - upper) / mapper!.visible.height,
    );
  }

  final all = points.values.toList()..sort();
  final face = [
    for (final name in faceNames)
      if (points[name] case final y?) y
  ]..sort();
  final ankles = [
    for (final name in ['leftAnkle', 'rightAnkle'])
      if (points[name] case final y?) y,
  ]..sort();
  final hasEndpoints = face.isNotEmpty && ankles.length == 2;
  return (
    allPoints: all.length >= 2 ? span(all.first, all.last) : null,
    faceToLowAnkle: hasEndpoints ? span(face.first, ankles.last) : null,
    medianToMeanAnkle:
        hasEndpoints ? span(_median(face), _median(ankles)) : null,
    faceCount: face.length,
    ankleCount: ankles.length,
    visible: mapper?.visible,
    pose: pose,
    veto: veto,
  );
}
