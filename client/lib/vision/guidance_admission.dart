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
  }) {
    final geometry = evidence.guidanceGeometry;
    final blocked = blocksGeometry(geometry);
    return GuidanceAdmission._(
      _decide(eligibility, eligibility?.position, currentFrame,
          evidence.canGuidePosition, blocked, recovery?.position),
      _decide(eligibility, eligibility?.fullBody, currentFrame,
          evidence.canAssessFullBody, blocked, recovery?.fullBody),
      geometry,
    );
  }

  const GuidanceAdmission._(this.position, this.fullBody, this.geometry);

  static const ruleVersion = 'W06.0-2';
  static const formalEnabled = false;

  static bool blocksGeometry(GuidanceGeometryEvidence? geometry) =>
      geometry != null &&
      geometry.torsoTiltDegrees >= 35 &&
      geometry.shoulderSideMarginFraction <= .15 &&
      geometry.spanToCropShortSide <= .33;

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
    bool blocked,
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
    final reason = switch ((wouldAdmit, blocked, recovery?.state)) {
      (true, true, _) => GuidanceAdmissionReason.compactTiltedSidePose,
      (true, false, GuidanceState.pending || GuidanceState.unavailable) =>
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
