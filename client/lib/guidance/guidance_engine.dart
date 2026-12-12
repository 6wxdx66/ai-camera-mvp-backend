import 'dart:math' as math;

import 'composition_templates.dart';
import 'guidance_models.dart';

/// 纯 Dart 的分步引导状态机。
///
/// 输入是原生/检测层给出的归一化主体框，输出是一步动作 + 原因。
/// 不依赖 Flutter，方便单测；UI 只负责把 GuidanceFrame 画出来。
class GuidanceEngine {
  String? _selectedSchemeId;

  void reset() {
    _selectedSchemeId = null;
  }

  void selectScheme(String id) {
    _selectedSchemeId = id;
  }

  GuidanceFrame evaluate({
    required List<SubjectBox> subjects,
    required PreferenceProfile profile,
    bool manual = false,
  }) {
    final scheme = _selectedSchemeId == null
        ? CompositionTemplates.ordered(profile).first
        : CompositionTemplates.byId(_selectedSchemeId!, profile);

    if (manual) {
      return GuidanceFrame(
        step: GuidanceStep.manual,
        title: '引导已关闭',
        instruction: '手动构图，按快门即可。',
        reason: '需要时再打开引导。',
        scheme: scheme,
        progress: 0.0,
        autoReady: false,
      );
    }

    if (subjects.isEmpty) {
      return GuidanceFrame(
        step: GuidanceStep.detect,
        title: '第 1 步 · 找到人物',
        instruction: '把人物放进取景框，让脸和上半身露出来。',
        reason: '先确认主体，再谈构图。',
        scheme: scheme,
        progress: 0.0,
        autoReady: false,
      );
    }

    final subject = subjects.reduce((a, b) => a.area >= b.area ? a : b);
    final target = scheme.target;

    // 1. 距离 / 人物大小
    final sizeRatio = subject.height / math.max(target.height, 0.001);
    if (sizeRatio < 0.62) {
      return GuidanceFrame(
        step: GuidanceStep.distance,
        title: '第 2 步 · 靠近一点',
        instruction: '往前走半步，或把手机靠近，让人物再大一点。',
        reason: '人物太小，画面会被背景抢走。',
        scheme: scheme,
        progress: sizeRatio.clamp(0.0, 1.0).toDouble(),
        autoReady: false,
        subject: subject,
      );
    }
    if (sizeRatio > 1.18) {
      return GuidanceFrame(
        step: GuidanceStep.distance,
        title: '第 2 步 · 退后一点',
        instruction: '往后退半步，别让头顶或脚被切掉。',
        reason: '人物太满，留白不够，画面会显得挤。',
        scheme: scheme,
        progress: 1.0,
        autoReady: false,
        subject: subject,
      );
    }

    // 2. 高度 / 人物在画面中的上下位置
    final dy = subject.centerY - target.centerY;
    if (dy.abs() > 0.10) {
      final subjectLow = dy > 0;
      return GuidanceFrame(
        step: GuidanceStep.height,
        title: '第 3 步 · 调整机位高度',
        instruction: subjectLow
            ? '手机稍微降低一点，让人物在画面中上移。'
            : '手机稍微抬高一点，让人物在画面中下移。',
        reason: subjectLow
            ? '现在人物偏低，降低机位能让人物回到画面中间。'
            : '现在人物偏高，抬高机位能让人物更完整。',
        scheme: scheme,
        progress: (1 - dy.abs() / 0.35).clamp(0.0, 1.0).toDouble(),
        autoReady: false,
        subject: subject,
      );
    }

    // 3. 水平对齐
    final dx = subject.centerX - target.centerX;
    if (dx.abs() > 0.06) {
      final movePhoneRight = dx > 0;
      return GuidanceFrame(
        step: GuidanceStep.align,
        title: '第 4 步 · 对齐虚线框',
        instruction: movePhoneRight
            ? '手机向右平移，让人物进入左侧虚线框。'
            : '手机向左平移，让人物进入右侧虚线框。',
        reason: scheme.reason,
        scheme: scheme,
        progress: (1 - dx.abs() / 0.30).clamp(0.0, 1.0).toDouble(),
        autoReady: false,
        subject: subject,
      );
    }

    // 4. 主体完整 + 稳定，可自动抓拍
    final insideSafeArea = subject.left > 0.03 &&
        subject.top > 0.03 &&
        subject.right < 0.97 &&
        subject.bottom < 0.97;

    if (!insideSafeArea) {
      return GuidanceFrame(
        step: GuidanceStep.align,
        title: '再退半步',
        instruction: '让人物四边都留一点空间，别贴边。',
        reason: '主体贴边时，裁切和自动抓拍都容易出废片。',
        scheme: scheme,
        progress: 0.8,
        autoReady: false,
        subject: subject,
      );
    }

    return GuidanceFrame(
      step: GuidanceStep.ready,
      title: '可以拍了',
      instruction: '保持 1 秒，让画面稳定。',
      reason: scheme.reason,
      scheme: scheme,
      progress: 1.0,
      autoReady: true,
      subject: subject,
    );
  }
}
