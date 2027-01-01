import 'shot_action_result.dart';
import 'shot_guidance.dart';

/// Converts an already-decided full-body distance result to Chinese UI copy.
ShotGuidance? toShotGuidance(ShotActionResult? result) =>
    switch (result?.action) {
      ShotDistanceAction.moveCloser => const ShotGuidance(
          id: 'fullBodyDistance.moveCloser',
          action: '靠近一点',
          reason: '人物在画面中偏小',
          explanation: '适当靠近可以突出人物，减少周围杂乱背景。',
        ),
      ShotDistanceAction.moveFarther => const ShotGuidance(
          id: 'fullBodyDistance.moveFarther',
          action: '退后一点',
          reason: '人物在画面中占比偏大',
          explanation: '适当退后可以为人物和周围环境留出更多空间。',
        ),
      null => null,
    };
