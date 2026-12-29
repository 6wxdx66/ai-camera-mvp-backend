import 'guidance_eligibility.dart';
import 'pose_validity.dart';
import 'vision_event.dart';

enum GuidanceAdmissionReason {
  trackingInactive,
  candidateUnconfirmed,
  rawEvidenceUnavailable,
  rawEvidenceMismatch,
  rawEvidenceInsufficient,
  supported,
}

typedef GuidanceAdmissionDecision = ({
  GuidanceAdmissionReason reason,
  GuidanceReason? candidateReason,
});

/// Consumer decision using the current RAW verdict from the session controller.
/// This stage exposes hypothetical decisions to diagnostics only.
class GuidanceAdmission {
  GuidanceAdmission.evaluate({
    required GuidanceEligibility? eligibility,
    required VisionResultEvent? currentFrame,
    required PoseValidity evidence,
  })  : position = _decide(eligibility, eligibility?.position, currentFrame,
            evidence.canGuidePosition),
        fullBody = _decide(eligibility, eligibility?.fullBody, currentFrame,
            evidence.canAssessFullBody);

  static const ruleVersion = 'W06.0-1';
  static const formalEnabled = false;

  final GuidanceAdmissionDecision position, fullBody;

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
  ) {
    final reason = switch (candidate?.state) {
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
    return (reason: reason, candidateReason: candidate?.reason);
  }

  Map<String, Object?> toJson() => {
        'ruleVersion': ruleVersion,
        'formalEnabled': formalEnabled,
        'position': _encode(position, wouldAdmitPosition),
        'fullBody': _encode(fullBody, wouldAdmitFullBody),
      };

  static Map<String, Object?> _encode(
          GuidanceAdmissionDecision decision, bool wouldAdmit) =>
      {
        'wouldAdmit': wouldAdmit,
        'reason': decision.reason.name,
        'candidateReason': decision.candidateReason?.name,
      };
}
