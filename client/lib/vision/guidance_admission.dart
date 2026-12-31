import 'guidance_eligibility.dart';
import 'pose_validity.dart';
import 'vision_event.dart';

enum GuidanceAdmissionReason {
  trackingInactive,
  candidateUnconfirmed,
  rawEvidenceUnavailable,
  rawEvidenceMismatch,
  rawEvidenceInsufficient,
  compactTiltedSidePose,
  invertedTorsoAndLegs,
  faceInTorsoBand,
  awaitingCleanConfirmation,
  supported,
}

typedef GuidanceAdmissionDecision = ({
  GuidanceAdmissionReason reason,
  GuidanceReason? candidateReason,
  bool previousWouldAdmit,
});

/// Consumer decision using the current RAW verdict from the session controller.
/// This stage exposes hypothetical decisions to diagnostics only.
class GuidanceAdmission {
  factory GuidanceAdmission.evaluate({
    required GuidanceEligibility? eligibility,
    required VisionResultEvent? currentFrame,
    required PoseValidity evidence,
    GuidanceEligibility? recovery,
    bool recoverPosition = true,
  }) {
    final geometry = evidence.guidanceGeometry;
    final veto = geometryVeto(geometry);
    return GuidanceAdmission._(
      _decide(
          eligibility,
          eligibility?.position,
          currentFrame,
          evidence.canGuidePosition,
          veto.position,
          recoverPosition ? recovery?.position : null),
      _decide(eligibility, eligibility?.fullBody, currentFrame,
          evidence.canAssessFullBody, veto.fullBody, recovery?.fullBody),
      geometry,
    );
  }

  const GuidanceAdmission._(this.position, this.fullBody, this.geometry);

  static const ruleVersion = 'W06.0-3';
  static const formalEnabled = false;

  static bool blocksGeometry(GuidanceGeometryEvidence? geometry) =>
      geometry != null &&
      geometry.torsoTiltDegrees >= 35 &&
      geometry.shoulderSideMarginFraction <= .15 &&
      geometry.spanToCropShortSide <= .33;

  static ({
    GuidanceAdmissionReason? position,
    GuidanceAdmissionReason? fullBody,
  }) geometryVeto(GuidanceGeometryEvidence? geometry) {
    if (blocksGeometry(geometry)) {
      const reason = GuidanceAdmissionReason.compactTiltedSidePose;
      return (position: reason, fullBody: reason);
    }
    if (geometry == null) return (position: null, fullBody: null);
    bool rises(double? component, double magnitude) =>
        component != null && component <= -magnitude;
    if (rises(geometry.torsoSignedVertical, .45) &&
        rises(geometry.leftTorsoSignedVertical, .30) &&
        rises(geometry.rightTorsoSignedVertical, .30) &&
        rises(geometry.hipToAnkleSignedVertical, .45)) {
      const reason = GuidanceAdmissionReason.invertedTorsoAndLegs;
      return (position: reason, fullBody: reason);
    }
    final vertical = geometry.torsoSignedVertical;
    final width = geometry.torsoHalfWidthRatio;
    if (vertical != null && vertical >= .8 && width != null) {
      final inBand = geometry.faceProjections.values.where((point) =>
          point.along >= .04 &&
          point.along <= .85 &&
          point.lateral <= width + .10);
      if (inBand.length >= 3) {
        return (
          position: null,
          fullBody: GuidanceAdmissionReason.faceInTorsoBand
        );
      }
    }
    return (position: null, fullBody: null);
  }

  final GuidanceAdmissionDecision position, fullBody;
  final GuidanceGeometryEvidence? geometry;

  bool get wouldAdmitPosition =>
      position.reason == GuidanceAdmissionReason.supported;
  bool get wouldAdmitFullBody =>
      fullBody.reason == GuidanceAdmissionReason.supported;
  bool get positionEnabled => formalEnabled && wouldAdmitPosition;
  bool get fullBodyEnabled => formalEnabled && wouldAdmitFullBody;

  static GuidanceAdmissionDecision _decide(
    GuidanceEligibility? eligibility,
    GuidanceCapability? candidate,
    VisionResultEvent? currentFrame,
    bool supportsCapability,
    GuidanceAdmissionReason? veto,
    GuidanceCapability? recovery,
  ) {
    final previous = switch (candidate?.state) {
      null => GuidanceAdmissionReason.trackingInactive,
      GuidanceState.unavailable ||
      GuidanceState.pending =>
        GuidanceAdmissionReason.candidateUnconfirmed,
      GuidanceState.confirmed when currentFrame == null =>
        GuidanceAdmissionReason.rawEvidenceUnavailable,
      GuidanceState.confirmed when !supportsCapability =>
        GuidanceAdmissionReason.rawEvidenceInsufficient,
      GuidanceState.confirmed
          when !identical(eligibility?.evidenceFrame, currentFrame) =>
        GuidanceAdmissionReason.rawEvidenceMismatch,
      GuidanceState.confirmed => GuidanceAdmissionReason.supported,
    };
    final wouldAdmit = previous == GuidanceAdmissionReason.supported;
    final reason = switch ((wouldAdmit, veto, recovery?.state)) {
      (true, final reason?, _) => reason,
      (true, null, GuidanceState.pending || GuidanceState.unavailable) =>
        GuidanceAdmissionReason.awaitingCleanConfirmation,
      _ => previous,
    };
    return (
      reason: reason,
      candidateReason: candidate?.reason,
      previousWouldAdmit: wouldAdmit
    );
  }

  Map<String, Object?> toJson() => {
        'ruleVersion': ruleVersion,
        'formalEnabled': formalEnabled,
        if (geometry case final value?) 'geometry': value.toJson(),
        'position': _encode(position, wouldAdmitPosition),
        'fullBody': _encode(fullBody, wouldAdmitFullBody),
      };

  static Map<String, Object?> _encode(
          GuidanceAdmissionDecision decision, bool wouldAdmit) =>
      {
        'wouldAdmit': wouldAdmit,
        'previousWouldAdmit': decision.previousWouldAdmit,
        'reason': decision.reason.name,
        'candidateReason': decision.candidateReason?.name,
      };
}
