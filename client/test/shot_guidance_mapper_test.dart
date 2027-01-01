import 'package:flutter_test/flutter_test.dart';
import 'package:photo_app/camera/shot_action_result.dart';
import 'package:photo_app/camera/shot_guidance_mapper.dart';

void main() {
  test('closer has the fixed small-subject reason and Chinese copy', () {
    const result = ShotActionResult.moveCloser;
    expect(result.action, ShotDistanceAction.moveCloser);
    expect(result.action!.reasonCode, ShotDistanceReason.subjectTooSmall);
    final guidance = toShotGuidance(result)!;
    expect(guidance.action, '靠近一点');
    expect(guidance.reason, '人物在画面中偏小');
    expect(guidance.explanation, '适当靠近可以突出人物，减少周围杂乱背景。');
  });

  test('farther has the fixed large-subject reason and neutral Chinese copy',
      () {
    const result = ShotActionResult.moveFarther;
    expect(result.action, ShotDistanceAction.moveFarther);
    expect(result.action!.reasonCode, ShotDistanceReason.subjectTooLarge);
    final guidance = toShotGuidance(result)!;
    expect(guidance.action, '退后一点');
    expect(guidance.reason, '人物在画面中占比偏大');
    expect(guidance.explanation, '适当退后可以为人物和周围环境留出更多空间。');
  });

  test('distinct no-action outcomes and missing results have no display', () {
    const states = {
      ShotActionResult.distanceSatisfied,
      ShotActionResult.insufficientEvidence,
      ShotActionResult.unavailable,
    };
    expect(states, hasLength(3));
    for (final state in states) {
      expect(state.action, isNull);
      expect(toShotGuidance(state), isNull);
    }
    expect(toShotGuidance(null), isNull);
  });

  test('IDs are stable for repeated decisions and distinct between actions',
      () {
    String? id(ShotActionResult result) => toShotGuidance(result)?.id;
    final closer = id(ShotActionResult.moveCloser);
    final farther = id(ShotActionResult.moveFarther);
    expect(closer, 'fullBodyDistance.moveCloser');
    expect(farther, 'fullBodyDistance.moveFarther');
    expect(closer, isNot(farther));
    expect(id(ShotActionResult.moveCloser), closer);
    expect(id(ShotActionResult.moveFarther), farther);
  });
}
