import 'dart:ui';

import 'guidance_models.dart';

/// MVP 只做人像三套规则模板，不做生成式构图。
/// target 是归一化坐标，原点左上。
class CompositionTemplates {
  static const _halfHeight = 0.58;
  static const _fullHeight = 0.78;

  static CompositionScheme _center(PreferenceProfile profile) {
    final full = profile.body == BodyPreference.fullBody;
    return CompositionScheme(
      id: 'center',
      label: '居中',
      reason: '人物放中间，画面最稳；适合正面半身或纪念照。',
      target: Rect.fromCenter(
        center: Offset(0.5, full ? 0.46 : 0.42),
        width: full ? 0.38 : 0.46,
        height: full ? _fullHeight : _halfHeight,
      ),
      tags: const {'centered', 'stable'},
    );
  }

  static CompositionScheme _leftThird(PreferenceProfile profile) {
    final full = profile.body == BodyPreference.fullBody;
    return CompositionScheme(
      id: 'left_third',
      label: '左三分',
      reason: '人物放左三分线，右侧留出视线方向的空间，画面更透气。',
      target: Rect.fromCenter(
        center: Offset(0.34, full ? 0.46 : 0.42),
        width: full ? 0.36 : 0.42,
        height: full ? _fullHeight : _halfHeight,
      ),
      tags: const {'negative_space', 'left'},
    );
  }

  static CompositionScheme _rightThird(PreferenceProfile profile) {
    final full = profile.body == BodyPreference.fullBody;
    return CompositionScheme(
      id: 'right_third',
      label: '右三分',
      reason: '人物放右三分线，左侧留出环境或视线空间，适合有背景的旅行照。',
      target: Rect.fromCenter(
        center: Offset(0.66, full ? 0.46 : 0.42),
        width: full ? 0.36 : 0.42,
        height: full ? _fullHeight : _halfHeight,
      ),
      tags: const {'negative_space', 'right'},
    );
  }

  static List<CompositionScheme> ordered(PreferenceProfile profile) {
    final center = _center(profile);
    final left = _leftThird(profile);
    final right = _rightThird(profile);
    if (profile.framing == FramingPreference.negativeSpace) {
      return [left, right, center];
    }
    return [center, left, right];
  }

  static CompositionScheme byId(String id, PreferenceProfile profile) {
    final all = ordered(profile);
    return all.firstWhere(
      (scheme) => scheme.id == id,
      orElse: () => all.first,
    );
  }
}
