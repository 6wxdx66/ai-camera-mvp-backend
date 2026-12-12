import 'dart:ui';

/// 引导步骤。顺序和 UI 文案绑定，不要随意改枚举顺序。
enum GuidanceStep { detect, distance, height, align, ready, manual }

enum BodyPreference { halfBody, fullBody }

enum FramingPreference { centered, negativeSpace }

/// 归一化主体框，坐标范围 0~1。
class SubjectBox {
  const SubjectBox({
    required this.left,
    required this.top,
    required this.right,
    required this.bottom,
    this.trackId = 0,
    this.confidence = 1,
  });

  final double left;
  final double top;
  final double right;
  final double bottom;
  final int trackId;
  final double confidence;

  double get width => (right - left).clamp(0.0, 1.0).toDouble();
  double get height => (bottom - top).clamp(0.0, 1.0).toDouble();
  double get area => width * height;
  double get centerX => (left + right) / 2;
  double get centerY => (top + bottom) / 2;

  static SubjectBox? fromMap(Map<dynamic, dynamic> map) {
    double? read(String key) => (map[key] as num?)?.toDouble();
    final left = read('left');
    final top = read('top');
    final right = read('right');
    final bottom = read('bottom');
    if (left == null || top == null || right == null || bottom == null) {
      return null;
    }
    final box = SubjectBox(
      left: left.clamp(0.0, 1.0).toDouble(),
      top: top.clamp(0.0, 1.0).toDouble(),
      right: right.clamp(0.0, 1.0).toDouble(),
      bottom: bottom.clamp(0.0, 1.0).toDouble(),
      trackId: (map['trackId'] as num?)?.toInt() ?? 0,
      confidence: (map['confidence'] as num?)?.toDouble() ?? 1,
    );
    return box.width > 0.01 && box.height > 0.01 ? box : null;
  }

  static List<SubjectBox> parseList(dynamic raw) {
    if (raw is! List) return const [];
    return raw
        .whereType<Map>()
        .map(SubjectBox.fromMap)
        .whereType<SubjectBox>()
        .toList();
  }
}

class CompositionScheme {
  const CompositionScheme({
    required this.id,
    required this.label,
    required this.reason,
    required this.target,
    required this.tags,
  });

  final String id;
  final String label;
  final String reason;
  final Rect target;
  final Set<String> tags;
}

class GuidanceFrame {
  const GuidanceFrame({
    required this.step,
    required this.title,
    required this.instruction,
    required this.reason,
    required this.scheme,
    required this.progress,
    required this.autoReady,
    this.subject,
  });

  final GuidanceStep step;
  final String title;
  final String instruction;
  final String reason;
  final CompositionScheme scheme;
  final double progress;
  final bool autoReady;
  final SubjectBox? subject;

  bool get isManual => step == GuidanceStep.manual;
}

class PreferenceProfile {
  const PreferenceProfile({
    this.body = BodyPreference.halfBody,
    this.framing = FramingPreference.centered,
    this.askAfterCapture = true,
  });

  final BodyPreference body;
  final FramingPreference framing;
  final bool askAfterCapture;

  PreferenceProfile copyWith({
    BodyPreference? body,
    FramingPreference? framing,
    bool? askAfterCapture,
  }) {
    return PreferenceProfile(
      body: body ?? this.body,
      framing: framing ?? this.framing,
      askAfterCapture: askAfterCapture ?? this.askAfterCapture,
    );
  }

  Map<String, dynamic> toMap() => {
        'body': body.name,
        'framing': framing.name,
        'askAfterCapture': askAfterCapture,
      };

  static PreferenceProfile fromMap(Map<String, dynamic> map) {
    BodyPreference body = BodyPreference.halfBody;
    FramingPreference framing = FramingPreference.centered;
    if (map['body'] == BodyPreference.fullBody.name) {
      body = BodyPreference.fullBody;
    }
    if (map['framing'] == FramingPreference.negativeSpace.name) {
      framing = FramingPreference.negativeSpace;
    }
    return PreferenceProfile(
      body: body,
      framing: framing,
      askAfterCapture: map['askAfterCapture'] as bool? ?? true,
    );
  }
}
