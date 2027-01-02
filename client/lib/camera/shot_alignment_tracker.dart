import 'dart:ui';

import 'shot_alignment_decision.dart';

final class ShotAlignmentStability {
  ShotAlignmentStability({
    required this.thresholds,
    required this.requiredObservations,
    required this.maxObservationGap,
  }) {
    if (requiredObservations < 1) {
      throw ArgumentError.value(
          requiredObservations, 'requiredObservations', 'Must be at least one');
    }
    if (maxObservationGap <= Duration.zero) {
      throw ArgumentError.value(
          maxObservationGap, 'maxObservationGap', 'Must be positive');
    }
  }

  final ShotAlignmentThresholds thresholds;
  final int requiredObservations;
  final Duration maxObservationGap;
}

/// One activation, with identity distinct even when labels are reused.
final class ShotAlignmentScope {
  ShotAlignmentScope._(this.sessionId, this.targetId, this.geometryId);

  final String sessionId, targetId;
  final int geometryId;
}

final class ShotAlignmentObservation {
  const ShotAlignmentObservation({
    required this.scope,
    required this.frameId,
    required this.subject,
    required this.target,
    required this.visiblePreview,
    required this.evidenceValid,
    required this.receivedAt,
    required this.deadline,
  });

  final ShotAlignmentScope scope;
  final int frameId;
  final Offset? subject, target;
  final Rect? visiblePreview;
  final bool evidenceValid;

  /// Both values use the same monotonic clock as the caller's current time.
  final Duration receivedAt, deadline;
}

enum ShotAlignmentHiddenReason {
  awaitingObservation,
  invalidated,
  expired,
  invalidEvidence
}

typedef ShotAlignmentSnapshot = ({
  ShotAlignmentState state,
  double? pixelDistance,
  double? normalizedDistance,
  int confirmationCount,
  ShotAlignmentObservation? observation,
  ShotAlignmentHiddenReason? hiddenReason,
});

/// Session-local stability for an external stream. No timers or callbacks.
final class ShotAlignmentTracker {
  ShotAlignmentTracker(this.config);

  final ShotAlignmentStability config;
  ShotAlignmentScope? _scope;
  int? _lastFrameId;
  Duration? _lastReceipt, _invalidatedAt, _lastNow;
  ShotAlignmentSnapshot _current =
      _hidden(ShotAlignmentHiddenReason.awaitingObservation);

  /// Start on a session, target or geometry change, or an explicit reset.
  /// Keep this token with its observations. Motion within a scope keeps it.
  ShotAlignmentScope beginScope({
    required String sessionId,
    required String targetId,
    required int geometryId,
  }) {
    final scope = ShotAlignmentScope._(sessionId, targetId, geometryId);
    _scope = scope;
    _lastFrameId = null;
    _lastReceipt = _invalidatedAt = null;
    _current = _hidden(ShotAlignmentHiddenReason.awaitingObservation);
    return scope;
  }

  /// Revoke the current evidence while retaining frame order for this scope.
  ShotAlignmentSnapshot invalidate(ShotAlignmentScope scope,
      {required Duration now}) {
    _advanceClock(now);
    if (!identical(scope, _scope)) return _expire(now);
    _invalidatedAt = now;
    return _current = _hidden(ShotAlignmentHiddenReason.invalidated);
  }

  ShotAlignmentSnapshot snapshot(Duration now) {
    _advanceClock(now);
    return _expire(now);
  }

  ShotAlignmentSnapshot observe(ShotAlignmentObservation observation,
      {required Duration now}) {
    _advanceClock(now);
    final priorFrame = _lastFrameId;
    if (!identical(observation.scope, _scope) ||
        observation.frameId < 0 ||
        (priorFrame != null && observation.frameId <= priorFrame)) {
      return _expire(now);
    }

    // Consume a frame ID even if its timing or evidence is rejected.
    _lastFrameId = observation.frameId;
    final receivedAt = observation.receivedAt;
    final priorReceipt = _lastReceipt;
    final revokedAt = _invalidatedAt;
    if (receivedAt > now ||
        (priorReceipt != null && receivedAt < priorReceipt) ||
        (revokedAt != null && receivedAt <= revokedAt)) {
      return _expire(now);
    }
    _lastReceipt = receivedAt;
    if (now >= observation.deadline) {
      return _current = _hidden(ShotAlignmentHiddenReason.expired);
    }

    final prior = _current.observation;
    final continuous = prior != null &&
        receivedAt < prior.deadline &&
        receivedAt - prior.receivedAt <= config.maxObservationGap;
    final previous = continuous ? _current.state : ShotAlignmentState.hidden;
    final decision = decideShotAlignment(
        subject: observation.subject,
        target: observation.target,
        visiblePreview: observation.visiblePreview,
        evidenceValid: observation.evidenceValid,
        previousState: previous,
        thresholds: config.thresholds);
    if (decision.state == ShotAlignmentState.hidden) {
      return _current = _hidden(ShotAlignmentHiddenReason.invalidEvidence);
    }

    var count = 0;
    if (decision.state == ShotAlignmentState.aligned) {
      count = previous == ShotAlignmentState.aligned
          ? config.requiredObservations
          : (continuous ? _current.confirmationCount : 0) + 1;
    }
    return _current = (
      state: count == config.requiredObservations
          ? ShotAlignmentState.aligned
          : ShotAlignmentState.aligning,
      pixelDistance: decision.pixelDistance,
      normalizedDistance: decision.normalizedDistance,
      confirmationCount: count,
      observation: observation,
      hiddenReason: null,
    );
  }

  void _advanceClock(Duration now) {
    if (_lastNow case final last? when now < last) {
      throw ArgumentError.value(
          now, 'now', 'Monotonic time cannot go backwards');
    }
    _lastNow = now;
  }

  ShotAlignmentSnapshot _expire(Duration now) {
    if (_current.observation case final observation?
        when now >= observation.deadline) {
      _current = _hidden(ShotAlignmentHiddenReason.expired);
    }
    return _current;
  }

  static ShotAlignmentSnapshot _hidden(ShotAlignmentHiddenReason reason) => (
        state: ShotAlignmentState.hidden,
        pixelDistance: null,
        normalizedDistance: null,
        confirmationCount: 0,
        observation: null,
        hiddenReason: reason,
      );
}
