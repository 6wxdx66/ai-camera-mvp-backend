enum ShotDistanceReason { subjectTooSmall, subjectTooLarge }

enum ShotDistanceAction {
  moveCloser(ShotDistanceReason.subjectTooSmall),
  moveFarther(ShotDistanceReason.subjectTooLarge);

  const ShotDistanceAction(this.reasonCode);

  final ShotDistanceReason reasonCode;
}

/// Dart-only result for the full-body portrait distance step.
enum ShotActionResult {
  moveCloser(ShotDistanceAction.moveCloser),
  moveFarther(ShotDistanceAction.moveFarther),
  distanceSatisfied(null),
  insufficientEvidence(null),
  unavailable(null);

  const ShotActionResult(this.action);

  final ShotDistanceAction? action;
}
