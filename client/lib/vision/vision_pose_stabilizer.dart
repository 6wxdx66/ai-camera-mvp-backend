import 'dart:math' as math;

import 'vision_event.dart';

class VisionDisplayPose {
  VisionDisplayPose(this.raw, Map<String, VisionPoint> points, this.box)
      : points = Map.unmodifiable(points);

  final VisionResultEvent raw;
  final Map<String, VisionPoint> points;
  final VisionRect<double>? box;
}

/// Causal display filter. Keeps one previous raw pose and its displayed pose.
class VisionPoseStabilizer {
  static const maxGapMs = 360;
  static const stillTimeConstantMs = 240.0;
  static const slowSpeed = .08;
  static const fastSpeed = .60;
  static const maxSubjectShift = .16;
  static const maxScaleRatio = 1.65;
  static const poseBoxMargin = .04;
  static const _torso = {
    'leftShoulder',
    'rightShoulder',
    'leftHip',
    'rightHip'
  };

  bool _enabled = false;
  VisionResultEvent? _seen;
  Map<String, VisionPoint> _previousRaw = const {};
  VisionDisplayPose? _display;
  String? resetReason;
  final _resetCounts = <String, int>{};
  int resetCount = 0;

  void _recordReset(String reason) {
    resetReason = reason;
    resetCount++;
    _resetCounts.update(reason, (count) => count + 1, ifAbsent: () => 1);
  }

  VisionDisplayPose? displayFor(VisionResultEvent? raw) =>
      identical(_display?.raw, raw) ? _display : null;

  void update(VisionResultEvent? raw,
      {required bool enabled, String clearReason = 'noResult'}) {
    if (_enabled != enabled) {
      _enabled = enabled;
      _reset('modeChanged');
    }
    if (!enabled || identical(_seen, raw)) return;
    _seen = raw;

    final subjects = raw?.subjects;
    if (raw == null || subjects == null || subjects.length != 1) {
      _reset(raw == null
          ? clearReason
          : subjects?.isEmpty == true
              ? 'noPerson'
              : 'ambiguousSubjects');
      _seen = raw;
      return;
    }
    final subject = subjects.single;
    final points = <String, VisionPoint>{};
    for (final keypoint in subject.keypoints) {
      final point = keypoint.position;
      if (keypoint.valid &&
          point != null &&
          point.x.isFinite &&
          point.y.isFinite) {
        points[keypoint.name] = point;
      }
    }
    final previous = _display;
    final dt = previous == null
        ? 0
        : raw.frameReceivedAtMs - previous.raw.frameReceivedAtMs;
    final reason = previous == null
        ? null
        : _historyRejection(previous.raw, raw, points, dt);
    if (reason != null) _recordReset(reason);
    final stable = {
      for (final entry in points.entries)
        entry.key: previous != null && reason == null
            ? _follow(entry.value, _previousRaw[entry.key],
                previous.points[entry.key], dt)
            : entry.value,
    };
    if (previous != null &&
        reason == null &&
        _previousRaw.keys.any((key) => !points.containsKey(key))) {
      _recordReset('pointLost');
    }
    final box = previous != null &&
            reason == null &&
            subject.box != null &&
            subject.boxSource == VisionBoxSource.poseDerived &&
            stable.length >= 2
        ? _poseBox(stable.values)
        : subject.box;
    _previousRaw = points;
    _display = VisionDisplayPose(raw, stable, box);
  }

  String? _historyRejection(VisionResultEvent previous, VisionResultEvent next,
      Map<String, VisionPoint> points, int dt) {
    if (previous.header.sessionId != next.header.sessionId)
      return 'sessionChanged';
    if (previous.geometryId != next.geometryId) return 'geometryChanged';
    if (dt <= 0) return 'nonIncreasingTime';
    if (dt > maxGapMs) return 'sampleGap';
    final oldSubject = previous.subjects!.single;
    final nextSubject = next.subjects!.single;
    if (oldSubject.trackingId != nextSubject.trackingId)
      return 'trackingChanged';
    final oldBox = oldSubject.box, newBox = nextSubject.box;
    if (oldBox != null && newBox != null) {
      for (final (before, after) in [
        (oldBox.right - oldBox.left, newBox.right - newBox.left),
        (oldBox.bottom - oldBox.top, newBox.bottom - newBox.top)
      ]) {
        if (math.max(before, after) > math.min(before, after) * maxScaleRatio)
          return 'subjectScaleChanged';
      }
      final a = VisionPoint(
          (oldBox.left + oldBox.right) / 2, (oldBox.top + oldBox.bottom) / 2);
      final b = VisionPoint(
          (newBox.left + newBox.right) / 2, (newBox.top + newBox.bottom) / 2);
      if (_distance(a, b) > maxSubjectShift) return 'subjectMoved';
    }
    final common = points.keys.where(_previousRaw.containsKey).toList();
    if (common.length < 3) return 'insufficientSharedPoints';
    final torso = common.where(_torso.contains).toList();
    final anchors = torso.length >= 2 ? torso : common;
    final shifts = anchors
        .map((name) => _distance(points[name]!, _previousRaw[name]!))
        .toList()
      ..sort();
    return shifts[shifts.length ~/ 2] > maxSubjectShift ? 'subjectMoved' : null;
  }

  VisionPoint _follow(VisionPoint raw, VisionPoint? previousRaw,
      VisionPoint? displayed, int dt) {
    if (previousRaw == null || displayed == null) return raw;
    final speed = _distance(raw, previousRaw) * 1000 / dt;
    if (speed >= fastSpeed) return raw;
    final speedFactor =
        ((speed - slowSpeed) / (fastSpeed - slowSpeed)).clamp(0.0, 1.0);
    final timeConstant = stillTimeConstantMs * (1 - speedFactor);
    final weight = 1 - math.exp(-dt / timeConstant);
    return VisionPoint(displayed.x + (raw.x - displayed.x) * weight,
        displayed.y + (raw.y - displayed.y) * weight);
  }

  void _reset(String reason) {
    _seen = null;
    _display = null;
    _previousRaw = const {};
    _recordReset(reason);
  }

  Map<String, Object?> diagnostics(VisionResultEvent? raw) {
    final display = displayFor(raw);
    final subjects = raw?.subjects;
    final single =
        subjects != null && subjects.length == 1 ? subjects.single : null;
    return {
      'mode': _enabled ? 'stabilized' : 'raw',
      'method': _enabled ? 'timeAdaptiveEma' : null,
      'parameters': {
        'stillTimeConstantMs': stillTimeConstantMs,
        'slowSpeed': slowSpeed,
        'fastSpeed': fastSpeed,
        'maxGapMs': maxGapMs,
        'maxSubjectShift': maxSubjectShift,
        'maxScaleRatio': maxScaleRatio,
        'poseBoxMargin': poseBoxMargin,
      },
      'resetReason': resetReason,
      'resetCounts': Map.of(_resetCounts),
      'space': 'upright_crop_normalized',
      'frameId': raw?.frameId,
      'geometryId': raw?.geometryId,
      'validPointCount': subjects?.fold<int>(
          0, (n, s) => n + s.keypoints.where((p) => p.valid).length),
      'rawBox': _edges(single?.box),
      'stableDisplayBox': _edges(display?.box),
      'pointDeltas': display == null || single == null
          ? null
          : {
              for (final keypoint in single.keypoints)
                if (display.points[keypoint.name] case final VisionPoint point)
                  keypoint.name: [
                    point.x - keypoint.position!.x,
                    point.y - keypoint.position!.y
                  ],
            },
    };
  }
}

double _distance(VisionPoint a, VisionPoint b) =>
    math.sqrt(math.pow(a.x - b.x, 2) + math.pow(a.y - b.y, 2));

VisionRect<double> _poseBox(Iterable<VisionPoint> points) {
  final xs = points.map((p) => p.x);
  final ys = points.map((p) => p.y);
  const margin = VisionPoseStabilizer.poseBoxMargin;
  return VisionRect(xs.reduce(math.min) - margin, ys.reduce(math.min) - margin,
      xs.reduce(math.max) + margin, ys.reduce(math.max) + margin);
}

List<double>? _edges(VisionRect<double>? box) =>
    box == null ? null : [box.left, box.top, box.right, box.bottom];
