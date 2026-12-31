import 'dart:math' as math;

import 'pose_validity.dart';
import 'vision_event.dart';

enum GuidanceState { unavailable, pending, confirmed }

enum GuidanceReason {
  awaitingEvidence,
  insufficientFrames,
  insufficientDuration,
  confirmed,
  geometryChanged,
  sessionChanged,
  subjectChanged,
  discontinuity,
  noSubject,
  expired,
  partialBody,
  inconsistentPose,
  insufficientEvidence,
  modelUnavailable,
}

typedef GuidanceCapability = ({
  GuidanceState state,
  GuidanceReason reason,
  int frames,
  int spanMs,
});

class GuidanceEligibility {
  const GuidanceEligibility(this.position, this.fullBody, this.lastReset,
      {this.evidenceFrame});
  final GuidanceCapability position, fullBody;
  final GuidanceReason lastReset;
  final VisionResultEvent? evidenceFrame;

  Map<String, Object?> toJson() {
    Map<String, Object?> encode(GuidanceCapability gate) => {
          'state': gate.state.name,
          'reason': gate.reason.name,
          'frames': gate.frames,
          'spanMs': gate.spanMs,
        };
    return {
      'position': encode(position),
      'fullBody': encode(fullBody),
      'lastReset': lastReset.name,
    };
  }
}

class GuidanceConfirmationRules {
  const GuidanceConfirmationRules({
    this.positionFrames = 2,
    this.fullBodyFrames = 3,
    this.positionSpanMs = 220,
    this.fullBodySpanMs = 300,
    this.maxGapMs = 350,
    this.maxRelativeTorsoShift = 1.0,
    this.maxTorsoScaleRatio = 1.8,
  });

  final int positionFrames,
      fullBodyFrames,
      positionSpanMs,
      fullBodySpanMs,
      maxGapMs;
  final double maxRelativeTorsoShift, maxTorsoScaleRatio;
}

/// Observes only admitted raw frames. Native and local receipt spans are
/// evaluated separately. Neither current time nor painting creates evidence.
class GuidanceEligibilityTracker {
  GuidanceEligibilityTracker({this.rules = const GuidanceConfirmationRules()});

  final GuidanceConfirmationRules rules;
  final _position = _Evidence();
  final _fullBody = _Evidence();
  (String, int)? _scope;
  int? _lastFrame, _lastNativeMs;
  Duration? _lastReceipt, _deadline;
  VisionResultEvent? _evidenceFrame;
  ({double x, double y, double scale})? _anchor;
  GuidanceReason _lastReset = GuidanceReason.awaitingEvidence;

  void invalidate(GuidanceReason reason) {
    _position.reset(reason);
    _fullBody.reset(reason);
    _anchor = null;
    _deadline = null;
    _evidenceFrame = null;
    _lastReset = reason;
  }

  void observe({
    required VisionResultEvent frame,
    required String sessionId,
    required int geometryId,
    required PoseValidity validity,
    required Duration receipt,
    required Duration now,
    required Duration deadline,
    bool allowFullBodyEvidence = true,
  }) {
    if (frame.header.sessionId != sessionId ||
        frame.geometryId != geometryId ||
        now >= deadline ||
        receipt > now ||
        (frame.status != VisionResultStatus.ok &&
            frame.status != VisionResultStatus.partial)) {
      return;
    }
    final scope = (sessionId, geometryId);
    if (scope != _scope) {
      final old = _scope;
      if (old != null)
        invalidate(old.$1 == sessionId
            ? GuidanceReason.geometryChanged
            : GuidanceReason.sessionChanged);
      _scope = scope;
      _lastFrame = _lastNativeMs = null;
      _lastReceipt = null;
    }
    final native = frame.frameReceivedAtMs;
    final previousFrame = _lastFrame;
    final previousNative = _lastNativeMs;
    final previousReceipt = _lastReceipt;
    if (previousFrame != null && frame.frameId <= previousFrame) return;
    if (previousNative != null && native <= previousNative) return;
    if (previousReceipt != null && receipt < previousReceipt) return;

    final current = validity.torsoAnchor;
    final previous = _anchor;
    final previousDeadline = _deadline;
    if (_position.frames != 0) {
      if (previousDeadline != null && now >= previousDeadline) {
        invalidate(GuidanceReason.expired);
      } else if (native - previousNative! > rules.maxGapMs ||
          receipt - previousReceipt! > Duration(milliseconds: rules.maxGapMs)) {
        invalidate(GuidanceReason.discontinuity);
      } else if (current != null && previous != null) {
        final dx = current.x - previous.x, dy = current.y - previous.y;
        final largest = math.max(current.scale, previous.scale);
        if (largest / math.min(current.scale, previous.scale) >
                rules.maxTorsoScaleRatio ||
            math.sqrt(dx * dx + dy * dy) >
                largest * rules.maxRelativeTorsoShift) {
          invalidate(GuidanceReason.subjectChanged);
        }
      }
    }

    _lastFrame = frame.frameId;
    _lastNativeMs = native;
    _lastReceipt = receipt;
    if (current == null || !validity.canGuidePosition) {
      invalidate(switch (validity.state) {
        PoseValidityState.noSubject => GuidanceReason.noSubject,
        PoseValidityState.partialBody => GuidanceReason.partialBody,
        PoseValidityState.possibleInvalidPose =>
          GuidanceReason.inconsistentPose,
        _ => GuidanceReason.insufficientEvidence,
      });
      return;
    }

    _deadline = deadline;
    _evidenceFrame = frame;
    _anchor = current;
    _position.add(native, receipt);
    if (validity.canAssessFullBody && allowFullBodyEvidence) {
      _fullBody.add(native, receipt);
    } else {
      _fullBody.reset(allowFullBodyEvidence
          ? GuidanceReason.partialBody
          : GuidanceReason.inconsistentPose);
    }
  }

  GuidanceEligibility snapshot(Duration now) {
    if (_deadline case final deadline? when now >= deadline) {
      final expired = _Evidence().evaluate(1, 0, empty: GuidanceReason.expired);
      return GuidanceEligibility(expired, expired, GuidanceReason.expired);
    }
    return GuidanceEligibility(
      _position.evaluate(rules.positionFrames, rules.positionSpanMs),
      _fullBody.evaluate(rules.fullBodyFrames, rules.fullBodySpanMs),
      _lastReset,
      evidenceFrame: _evidenceFrame,
    );
  }
}

class _Evidence {
  int frames = 0, spanMs = 0;
  int _firstNative = 0;
  Duration _firstReceipt = Duration.zero;
  GuidanceReason _empty = GuidanceReason.awaitingEvidence;

  void reset(GuidanceReason reason) {
    frames = spanMs = 0;
    _empty = reason;
  }

  void add(int native, Duration receipt) {
    if (frames == 0) {
      _firstNative = native;
      _firstReceipt = receipt;
    }
    frames++;
    spanMs = math.min(
        native - _firstNative, (receipt - _firstReceipt).inMilliseconds);
  }

  GuidanceCapability evaluate(int minFrames, int minSpan,
      {GuidanceReason? empty}) {
    final reason = frames == 0
        ? empty ?? _empty
        : frames < minFrames
            ? GuidanceReason.insufficientFrames
            : spanMs < minSpan
                ? GuidanceReason.insufficientDuration
                : GuidanceReason.confirmed;
    return (
      state: frames == 0
          ? GuidanceState.unavailable
          : reason == GuidanceReason.confirmed
              ? GuidanceState.confirmed
              : GuidanceState.pending,
      reason: reason,
      frames: frames,
      spanMs: spanMs,
    );
  }
}
