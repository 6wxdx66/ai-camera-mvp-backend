import 'dart:collection';

import 'guidance_evidence_recorder.dart';
import 'vision_distance_recorder.dart';
import 'vision_event.dart';

/// Page-local Debug telemetry. All timeline times use the same Dart stopwatch.
class VisionTimeline {
  VisionTimeline(
      {Duration Function()? elapsed,
      this.capacity = 240,
      this.criticalCapacity = 192})
      : assert(capacity > 0),
        assert(criticalCapacity > 0),
        _elapsed = elapsed ?? _clock() {
    _origin = _elapsed();
  }

  static Duration Function() _clock() {
    final watch = Stopwatch()..start();
    return () => watch.elapsed;
  }

  final Duration Function() _elapsed;
  final int capacity, criticalCapacity;
  final guidanceEvidence = GuidanceEvidenceRecorder();
  final distanceMeasurements = VisionDistanceRecorder();
  int? get sessionAlias => _session == 0 ? null : _session;
  late Duration _origin;
  final _events = Queue<Map<String, Object?>>();
  final _critical = Queue<Map<String, Object?>>();
  final _counts = <String, int>{};
  final _gaps = <String, List<int>>{};
  final _continuousGaps = <String, List<int>>{};
  int _overwritten = 0, _summarized = 0, _sequence = 0, _round = 1;
  int _criticalOverwritten = 0;
  int _session = 0, _lastOrdinary = -1000, _lastClear = 0;
  int? _pendingReplaced, _droppedBeforeInference;
  bool? _drawable;
  String? _projectionReason;
  (int, String, String)? _gap;
  int? _continuousStart;
  final _continuousReasons = <String, int>{};
  String? _lastObservedBody;
  bool _sawFullCandidate = false;
  bool _positionConfirmed = false, _fullBodyConfirmed = false;
  bool _positionAdmitted = false, _fullBodyAdmitted = false;
  String mode = 'raw';
  String displayReason = 'waiting';
  double? zoom;
  String? previewLens, previewAspect;
  int get nowMs => (_elapsed() - _origin).inMilliseconds;
  int get lastClear => _lastClear;
  int get round => _round;

  void reset() {
    guidanceEvidence.resetRound();
    distanceMeasurements.resetRound();
    _origin = _elapsed();
    _round++;
    _events.clear();
    _critical.clear();
    _criticalOverwritten = 0;
    _counts.clear();
    _gaps.clear();
    _continuousGaps.clear();
    _overwritten = _summarized = _sequence = _lastClear = 0;
    _lastOrdinary = -1000;
    _pendingReplaced = _droppedBeforeInference = null;
    _gap = null;
    _continuousStart = null;
    _continuousReasons.clear();
    _lastObservedBody = null;
    _sawFullCandidate = false;
    _positionConfirmed = _fullBodyConfirmed = false;
    _positionAdmitted = _fullBodyAdmitted = false;
    note('round', 'manualStart');
  }

  void boundary(String reason) {
    _finishGap(nowMs, reason, interrupted: true);
    _drawable = null;
    _projectionReason = null;
    displayReason = reason;
    note('boundary', reason);
  }

  void sessionStarted() {
    _finishGap(nowMs, 'sessionConfirmed', interrupted: true);
    _session++;
    _pendingReplaced = _droppedBeforeInference = null;
    boundary('sessionConfirmed');
  }

  void note(String kind, String reason,
      {VisionResultEvent? result,
      VisionGeometryEvent? geometry,
      bool ordinary = false,
      bool? retained,
      int? knownAgeMs,
      Map<String, Object?>? details}) {
    final now = nowMs;
    bool? replaced, dropped;
    if (result != null &&
        (kind == 'result' ||
            (kind == 'discard' && reason == 'expiredOnArrival'))) {
      final pending = result.performance['pendingReplacedCount'];
      final stale = result.performance['droppedBeforeInferenceCount'];
      if (pending is int) {
        if (_pendingReplaced case final previous?)
          replaced = pending > previous;
        _pendingReplaced = pending;
      }
      if (stale is int) {
        if (_droppedBeforeInference case final previous?)
          dropped = stale > previous;
        _droppedBeforeInference = stale;
      }
      // Preserve the first observation of a change even within a sampled burst.
      if (replaced == true || dropped == true) ordinary = false;
    }
    _counts.update('$kind.$reason', (value) => value + 1, ifAbsent: () => 1);
    if (ordinary && now - _lastOrdinary < 350) {
      _summarized++;
      return;
    }
    if (ordinary) _lastOrdinary = now;
    if (_events.length == capacity) {
      _events.removeFirst();
      _overwritten++;
    }
    final subjects = result?.subjects;
    final seenPoints = subjects?.fold<int>(
        0,
        (count, subject) =>
            count + subject.keypoints.where((p) => p.valid).length);
    final event = <String, Object?>{
      'tMs': now,
      'seq': ++_sequence,
      'eventType': kind,
      'reason': reason,
      'mode': mode,
      if (_session > 0) 'session': _session,
      if (geometry != null || result != null)
        'geometryId': result?.geometryId ?? geometry?.geometryId,
      if (result != null) 'frameId': result.frameId,
      if (result != null) 'eventSeq': result.header.eventSeq,
      if (geometry != null || previewLens != null)
        'lens': geometry?.lens.name ?? previewLens,
      if (geometry != null || previewAspect != null)
        'aspectRatio': geometry == null
            ? previewAspect
            : switch (geometry.aspectRatio) {
                VisionAspectRatio.fourThree => '4:3',
                VisionAspectRatio.square => '1:1',
                VisionAspectRatio.sixteenNine => '16:9',
              },
      if (zoom != null) 'zoom': zoom,
      if (subjects != null) 'subjects': subjects.length,
      if (seenPoints != null) 'validPoints': seenPoints,
      if (retained != null) 'currentResultRetained': retained,
      if (knownAgeMs != null) 'knownAgeMs': knownAgeMs,
      if (replaced != null) 'pendingReplacedSincePreviousResult': replaced,
      if (dropped != null) 'staleInputDroppedSincePreviousResult': dropped,
      if (_drawable != null) 'drawableAtLastPaint': _drawable,
      if (result != null) ...{
        'nativeReceiveToEmitMs':
            result.header.emittedAtMs - result.frameReceivedAtMs,
        if (result.inferenceMs != null) 'inferenceMs': result.inferenceMs,
        for (final key in const [
          'preprocessMs',
          'pendingWaitMs',
          'ageAtInferenceStartMs',
          'callbackDispatchMs',
          'pendingReplacedCount',
          'busyBeforePreprocessCount',
          'preprocessStartedCount',
          'droppedBeforeInferenceCount',
          'droppedStaleGeometryCount',
        ])
          if (result.performance[key] != null) key: result.performance[key],
      },
      ...?details,
    };
    _events.addLast(event);
    if (_isCritical(event)) {
      if (_critical.length == criticalCapacity) {
        _critical.removeFirst();
        _criticalOverwritten++;
      }
      _critical.addLast(event);
    }
  }

  bool _isCritical(Map<String, Object?> event) {
    switch (event['eventType']) {
      case 'round':
      case 'boundary':
      case 'geometry':
        return true;
      case 'poseValidity':
        final previous = _lastObservedBody;
        final next = _lastObservedBody = event['reason'] as String;
        if (next != 'fullBodyCandidate') return false;
        final first = !_sawFullCandidate;
        _sawFullCandidate = true;
        return first ||
            previous == 'partialBody' ||
            previous == 'upperBodyUsable';
      case 'guidanceEligibility':
        final value = event['guidanceEligibility'] as Map?;
        final position = (value?['position'] as Map?)?['state'] == 'confirmed';
        final fullBody = (value?['fullBody'] as Map?)?['state'] == 'confirmed';
        final admission = event['guidanceAdmission'] as Map?;
        final positionAdmitted =
            (admission?['position'] as Map?)?['wouldAdmit'] == true;
        final fullBodyAdmitted =
            (admission?['fullBody'] as Map?)?['wouldAdmit'] == true;
        final changed = position != _positionConfirmed ||
            fullBody != _fullBodyConfirmed ||
            positionAdmitted != _positionAdmitted ||
            fullBodyAdmitted != _fullBodyAdmitted;
        _positionConfirmed = position;
        _fullBodyConfirmed = fullBody;
        _positionAdmitted = positionAdmitted;
        _fullBodyAdmitted = fullBodyAdmitted;
        return changed;
      case 'continuousGapEnded':
        return (event['durationMs'] as int) > 500;
      default:
        return false;
    }
  }

  /// Called from the existing painter. Only state/reason transitions are recorded.
  void projection(bool drawable, String reason,
      {VisionResultEvent? result, VisionGeometryEvent? geometry}) {
    if (_drawable == drawable && _projectionReason == reason) return;
    final previous = _drawable;
    _drawable = drawable;
    _projectionReason = reason;
    final now = nowMs;
    if (!drawable && _gap != null && _gap!.$2 != reason) {
      _finishSegment(now, reason, interrupted: true, split: true);
      _gap = (now, reason, mode);
    }
    if (!drawable && previous == true) {
      _continuousStart = now;
      _continuousReasons.clear();
      _gap = (now, reason, mode);
      _lastClear = _sequence + 1;
      note('overlayHidden', reason, result: result, geometry: geometry);
    } else if (drawable) {
      _finishGap(now, 'drawable', interrupted: false);
      note('overlayVisible', 'drawable', result: result, geometry: geometry);
    } else {
      note('overlayUnavailable', reason, result: result, geometry: geometry);
    }
  }

  void suspend(String reason) {
    boundary(reason);
    projection(false, reason);
  }

  void _finishGap(int end, String reason, {required bool interrupted}) {
    final start = _continuousStart;
    if (start == null) return;
    final startMode = _gap!.$3;
    _finishSegment(end, reason, interrupted: interrupted);
    _continuousStart = null;
    final duration = end - start;
    if (duration == 0) return;
    final disposition = interrupted ? 'interrupted' : 'recovered';
    _accumulate(_continuousGaps, '$startMode.$disposition', duration);
    note('continuousGapEnded', reason, details: {
      'startMs': start,
      'endMs': end,
      'durationMs': duration,
      'startMode': startMode,
      'interrupted': interrupted,
      'reasonDurationMs': Map.of(_continuousReasons),
    });
  }

  void _finishSegment(int end, String reason,
      {required bool interrupted, bool split = false}) {
    final gap = _gap;
    if (gap == null) return;
    _gap = null;
    final (start, trigger, startMode) = gap;
    final duration = end - start;
    if (duration == 0) return;
    _continuousReasons.update(trigger, (value) => value + duration,
        ifAbsent: () => duration);
    final category =
        '$startMode.$trigger.${interrupted ? 'interrupted' : 'recovered'}';
    _accumulate(_gaps, category, duration);
    note('gapEnded', reason, details: {
      'startMs': start,
      'endMs': end,
      'durationMs': duration,
      'trigger': trigger,
      'startMode': startMode,
      'interrupted': interrupted,
      'continuousStartMs': _continuousStart,
      if (split) 'reasonChanged': true,
    });
  }

  void _accumulate(Map<String, List<int>> groups, String key, int duration) {
    final counters = groups.putIfAbsent(key, () => List.filled(6, 0));
    counters[0]++;
    if (duration > counters[1]) counters[1] = duration;
    if (duration > 500) counters[2]++;
    if (duration > 1000) counters[3]++;
    if (duration > 2000) counters[4]++;
    counters[5] += duration;
  }

  Map<String, Object?> export() {
    final now = nowMs;
    final gap = _gap;
    return {
      'version': 2,
      'round': _round,
      'clock': 'Dart monotonic ms since round start',
      'channelDelayMs': null,
      'capacity': capacity,
      'overwritten': _overwritten,
      'hasOverwritten': _overwritten > 0,
      'summarized': _summarized,
      'coverage': {
        'fromMs': _events.firstOrNull?['tMs'],
        'throughMs': _events.lastOrNull?['tMs'],
        'copiedAtMs': now
      },
      'counts': Map.of(_counts),
      'critical': {
        'capacity': criticalCapacity,
        'overwritten': _criticalOverwritten,
        'hasOverwritten': _criticalOverwritten > 0,
        'coverage': {
          'fromMs': _critical.firstOrNull?['tMs'],
          'throughMs': _critical.lastOrNull?['tMs'],
          'copiedAtMs': now,
        },
        'events': _critical.toList(),
      },
      'gaps': {
        for (final e in _gaps.entries)
          e.key: {
            'count': e.value[0],
            'maxMs': e.value[1],
            'over500Ms': e.value[2],
            'over1000Ms': e.value[3],
            'over2000Ms': e.value[4],
          },
      },
      'segmentDurationMs': {
        for (final e in _gaps.entries) e.key: e.value[5],
      },
      'continuousGaps': {
        for (final e in _continuousGaps.entries)
          e.key: {
            'count': e.value[0],
            'maxMs': e.value[1],
            'over500Ms': e.value[2],
            'over1000Ms': e.value[3],
            'over2000Ms': e.value[4],
            'totalMs': e.value[5],
          },
      },
      'openContinuousGap': _continuousStart == null
          ? null
          : {
              'startMs': _continuousStart,
              'durationMs': now - _continuousStart!,
              'mode': gap!.$3,
            },
      'openGap': gap == null
          ? null
          : {
              'startMs': gap.$1,
              'trigger': gap.$2,
              'mode': gap.$3,
              'durationMs': now - gap.$1,
            },
      'events': _events.toList(),
    };
  }
}
