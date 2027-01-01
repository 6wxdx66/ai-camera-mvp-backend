import 'dart:async';
import 'dart:collection';

import 'package:flutter/foundation.dart';

import 'guidance_admission.dart';
import 'guidance_eligibility.dart';
import 'pose_validity.dart';
import 'vision_distance_recorder.dart';
import 'vision_event.dart';
import 'vision_event_parser.dart';
import 'vision_timeline.dart';

enum VisionResultPhase { waiting, noPerson, person, partial, failed, expired }

typedef _DistanceReceipt = ({int round, int tMs});

enum _VisionCount {
  malformed,
  unsupportedVersion,
  staleOrOutOfOrder,
  inferenceFailed,
  expiredOnArrival,
  expiredByTimer,
  receivedResultCount,
  successfulResultCount,
  personResultCount,
  noPersonResultCount,
  partialResultCount,
}

/// Processes one camera page's native stream independently of its widget tree.
class VisionSessionController extends ChangeNotifier {
  VisionSessionController({
    this.resultLifetime = const Duration(milliseconds: 450),
    Duration Function()? elapsed,
    this.timeline,
    bool trackGuidance = false,
  })  : _guidance = trackGuidance || timeline != null
            ? GuidanceEligibilityTracker()
            : null,
        _elapsed = elapsed ?? (Stopwatch()..start()).elapsedReader;

  final Duration resultLifetime;
  final VisionTimeline? timeline;
  final GuidanceEligibilityTracker? _guidance;
  // Only active after a geometric veto. The original tracker remains the W05
  // baseline, so its already-confirmed chain cannot supply clean recovery.
  GuidanceEligibilityTracker? _guidanceRecovery;
  bool _recoverGuidancePosition = false;
  (
    int,
    GuidanceState,
    GuidanceReason,
    GuidanceState,
    GuidanceReason,
    GuidanceReason,
    GuidanceAdmissionDecision,
    GuidanceAdmissionDecision
  )? _guidanceTraceKey;

  /// Cross-frame candidate evidence for diagnostics.
  GuidanceEligibility? get guidanceEligibility =>
      _guidance?.snapshot(_elapsed());

  GuidanceAdmission get guidanceAdmission {
    final now = _elapsed();
    return _admissionAt(_guidance?.snapshot(now), now);
  }

  GuidanceAdmission _admissionAt(
          GuidanceEligibility? eligibility, Duration now) =>
      GuidanceAdmission.evaluate(
          eligibility: eligibility,
          currentFrame: _result,
          evidence: _poseValidityAt(now),
          recovery: _guidanceRecovery?.snapshot(now),
          recoverPosition: _recoverGuidancePosition);

  void recordGuidanceEligibility() => _recordGuidanceEligibility(_result);

  void _recordGuidanceEligibility(VisionResultEvent? frame) {
    final trace = timeline;
    if (trace == null) return;
    final now = _elapsed();
    final value = _guidance!.snapshot(now);
    final admission = _admissionAt(value, now);
    final key = (
      trace.round,
      value.position.state,
      value.position.reason,
      value.fullBody.state,
      value.fullBody.reason,
      value.lastReset,
      admission.position,
      admission.fullBody
    );
    if (_guidanceTraceKey == key) return;
    _guidanceTraceKey = key;
    trace.note('guidanceEligibility', value.fullBody.state.name,
        result: frame,
        geometry: _geometry,
        details: {
          if (frame != null)
            'frameRole': identical(frame, _result) ? 'current' : 'cleared',
          'guidanceEligibility': value.toJson(),
          'guidanceAdmission': admission.toJson(),
        });
  }

  void _diagnose(String kind, String reason,
      {VisionResultEvent? event,
      bool ordinary = false,
      bool? retained,
      int? knownAgeMs}) {
    timeline?.note(kind, reason,
        result: event,
        geometry: _geometry,
        ordinary: ordinary,
        retained: retained,
        knownAgeMs: knownAgeMs);
  }

  void _reject(String reason, VisionEvent event) {
    _diagnose('discard', reason,
        event: event is VisionResultEvent ? event : null,
        retained: _result != null);
  }

  final Duration Function() _elapsed;
  final _pending = Queue<(VisionEvent, Duration, _DistanceReceipt?)>();
  final _samples = Queue<(Duration, double)>();
  final _nativeAges = Queue<int>();
  Map<String, Object?>? _latestPerformance;
  Timer? _expiry;
  Duration? _resultDeadline;
  (VisionResultEvent?, VisionGeometryEvent?, String?, bool)? _validityKey;
  PoseValidity? _validity;
  PoseValidity? _lastRecordedValidity;
  int? _lastValidityRound;
  String? _sessionId;
  bool _binding = false;
  int _lastSequence = -1;
  int _lastResultFrame = -1;
  int _geometryFloor = -1;
  bool _changingGeometry = false;
  VisionGeometryEvent? _previousGeometry;
  VisionGeometryEvent? _candidateGeometry;
  VisionStateEvent? _state;
  VisionGeometryEvent? _geometry;
  VisionResultEvent? _result;
  VisionResultEvent? _firstSuccess;
  int? _lastSuccessFrame;
  VisionResultStatus? _lastStatus;
  VisionState _model = VisionState.uninitialized;
  VisionResultPhase _phase = VisionResultPhase.waiting;
  String? _errorCode;
  final _lifetimeCounts = List<int>.filled(_VisionCount.values.length, 0);
  final _sessionCounts = List<int>.filled(_VisionCount.values.length, 0);
  Duration? _sessionStartedAt;

  String? get sessionId => _sessionId;
  VisionState get model => _model;
  VisionGeometryEvent? get geometry => _geometry;
  VisionResultEvent? get result => _result;

  VisionDistanceRecord? get currentDistanceMeasurement {
    final current = timeline?.distanceMeasurements.current;
    final deadline = _resultDeadline;
    return current != null && deadline != null && _elapsed() < deadline
        ? current
        : null;
  }

  /// Current raw evidence for callers implementing guidance. An elapsed
  /// deadline invalidates evidence even before the UI expiry callback runs.
  PoseValidity get poseValidity => _poseValidityAt(_elapsed());

  PoseValidity _poseValidityAt(Duration now) {
    final deadline = _resultDeadline;
    final fresh = deadline != null && now < deadline;
    final key = (_result, _geometry, _sessionId, fresh);
    if (key == _validityKey) return _validity!;
    _validityKey = key;
    return _validity = const PoseValidityEvaluator().evaluate(
        result: _result,
        geometry: _geometry,
        sessionId: _sessionId,
        fresh: fresh,
        measureDistance: timeline != null);
  }

  void recordPoseValidity() {
    final trace = timeline;
    if (trace == null) return;
    final value = poseValidity;
    final previous = _lastRecordedValidity;
    if (_lastValidityRound == trace.round &&
        previous?.state == value.state &&
        setEquals(previous?.reasons, value.reasons)) return;
    _lastRecordedValidity = value;
    _lastValidityRound = trace.round;
    trace.note('poseValidity', value.state.name,
        result: _result,
        geometry: _geometry,
        details: {'poseValidity': value.toJson()});
  }

  bool get firstInferenceSucceeded => _firstSuccess != null;
  VisionResultPhase get phase => _phase;
  VisionResultStatus? get lastStatus => _lastStatus;
  String? get errorCode => _errorCode;
  int? get personCount =>
      _phase == VisionResultPhase.noPerson ? 0 : _result?.subjects?.length;
  int? get validPointCount => _phase == VisionResultPhase.noPerson
      ? 0
      : _result?.subjects?.fold<int>(
          0,
          (sum, subject) =>
              sum + subject.keypoints.where((p) => p.valid).length);
  double? get lastInferenceMs => _samples.lastOrNull?.$2;
  double? get averageInferenceMs {
    final samples = _recentSamples;
    if (samples.isEmpty) return null;
    return samples.fold(0.0, (sum, sample) => sum + sample.$2) / samples.length;
  }

  double? get receivedHz {
    final samples = _recentSamples;
    if (samples.length < 2) return null;
    final span = (samples.last.$1 - samples.first.$1).inMicroseconds;
    return span <= 0 ? null : (samples.length - 1) * 1000000 / span;
  }

  List<(Duration, double)> get _recentSamples {
    final cutoff = _elapsed() - const Duration(seconds: 3);
    return _samples.where((sample) => sample.$1 >= cutoff).toList();
  }

  void beginBinding({String reason = 'previewBinding'}) {
    timeline?.boundary(reason);
    _reset(VisionState.uninitialized, evidenceReason: reason);
    _binding = true;
    notifyListeners();
  }

  void confirmSession(Object? id) {
    if (id is! String || id.isEmpty) {
      stop();
      return;
    }
    if (id == _sessionId && !_binding) return;
    if (!_binding) _reset(VisionState.uninitialized);
    _sessionCounts.fillRange(0, _sessionCounts.length, 0);
    _sessionStartedAt = _elapsed();
    _sessionId = id;
    timeline?.sessionStarted();
    _binding = false;
    final events = _pending.toList();
    _pending.clear();
    for (final (event, received, distanceReceipt) in events) {
      _accept(event, received, distanceReceipt);
    }
    notifyListeners();
  }

  void stop({String reason = 'sessionStopped'}) {
    timeline?.boundary(reason);
    _reset(VisionState.stopped,
        evidenceReason: reason,
        guidanceReason: switch (reason) {
          'orientationChange' ||
          'aspectChange' =>
            GuidanceReason.geometryChanged,
          'background' || 'secondaryPage' => GuidanceReason.modelUnavailable,
          _ => GuidanceReason.sessionChanged,
        });
    notifyListeners();
  }

  void _reset(VisionState state,
      {GuidanceReason guidanceReason = GuidanceReason.sessionChanged,
      String evidenceReason = 'sessionChanged'}) {
    _clearResult(
        guidanceReason: guidanceReason, evidenceReason: evidenceReason);
    _pending.clear();
    _samples.clear();
    _nativeAges.clear();
    _latestPerformance = null;
    _sessionId = null;
    _sessionStartedAt = null;
    _binding = false;
    _state = null;
    _geometry = null;
    _firstSuccess = null;
    _lastSuccessFrame = null;
    _errorCode = null;
    _lastSequence = _lastResultFrame = _geometryFloor = -1;
    _changingGeometry = false;
    _previousGeometry = _candidateGeometry = null;
    _model = state;
  }

  void beginGeometryChange() {
    timeline?.boundary('zoomChanging');
    if (!_changingGeometry) _previousGeometry = _geometry;
    _changingGeometry = true;
    _geometry = null;
    _clearResult(
        guidanceReason: GuidanceReason.geometryChanged,
        evidenceReason: 'zoomChanging');
    notifyListeners();
  }

  void finishGeometryChange({required bool applied, int? nativeFloor}) {
    if (!_changingGeometry) return;
    _diagnose('geometry', applied ? 'zoomApplied' : 'zoomUnchanged');
    final previous = _previousGeometry;
    final candidate = _candidateGeometry;
    _changingGeometry = false;
    _previousGeometry = _candidateGeometry = null;
    if (applied && previous != null) _geometryFloor = previous.geometryId;
    if (nativeFloor != null) {
      final minimum = applied ? nativeFloor : nativeFloor - 1;
      if (minimum > _geometryFloor) _geometryFloor = minimum;
    }
    if (candidate != null && candidate.geometryId > _geometryFloor) {
      _geometry = candidate;
    } else if (!applied &&
        previous != null &&
        previous.geometryId > _geometryFloor) {
      _geometry = previous;
    }
    notifyListeners();
  }

  /// Returns false only for legacy events so they can follow existing routing.
  bool dispatch(Object? message) {
    switch (parseVisionEvent(message, includeDebugPoints: timeline != null)) {
      case VisionIgnored(reason: VisionIgnoreReason.nonVisionEvent):
        return false;
      case VisionIgnored():
        return true;
      case VisionUnsupportedVersion():
        _count(_VisionCount.unsupportedVersion,
            current: _claimsCurrentSession(message));
      case VisionMalformed():
        _count(_VisionCount.malformed, current: _claimsCurrentSession(message));
      case VisionParsed(:final event):
        final received = _elapsed();
        final trace = timeline;
        final distanceReceipt = trace != null && event is VisionResultEvent
            ? (round: trace.round, tMs: trace.nowMs)
            : null;
        if (_binding) {
          _pending.addLast((event, received, distanceReceipt));
          if (_pending.length > 64) _pending.removeFirst();
          return true;
        }
        _accept(event, received, distanceReceipt);
    }
    notifyListeners();
    return true;
  }

  bool _claimsCurrentSession(Object? message) =>
      _sessionId != null &&
      message is Map &&
      message['sessionId'] == _sessionId;

  void _count(_VisionCount count, {bool current = true}) {
    _lifetimeCounts[count.index]++;
    if (current && _sessionStartedAt != null) _sessionCounts[count.index]++;
  }

  Map<String, int> _counts(List<int> values) => {
        for (final count in _VisionCount.values)
          count.name: values[count.index],
        'expired': values[_VisionCount.expiredOnArrival.index] +
            values[_VisionCount.expiredByTimer.index],
      };

  void recordChannelError() {
    _errorCode = 'VISION_CHANNEL_ERROR';
    notifyListeners();
  }

  void _accept(
      VisionEvent event, Duration received, _DistanceReceipt? distanceReceipt) {
    if (event.header.sessionId != _sessionId) {
      _reject('oldSession', event);
      _count(_VisionCount.staleOrOutOfOrder, current: false);
      return;
    }
    if (event is VisionResultEvent) _count(_VisionCount.receivedResultCount);
    if (event.header.eventSeq <= _lastSequence) {
      _reject('eventSequence', event);
      _count(_VisionCount.staleOrOutOfOrder);
      return;
    }
    switch (event) {
      case VisionStateEvent():
        _state = event;
        _model = event.state;
        timeline?.note('model', event.state.name);
        if (_model != VisionState.ready) {
          _geometry = _previousGeometry = _candidateGeometry = null;
          _firstSuccess = null;
          _lastSuccessFrame = null;
          _samples.clear();
          _clearResult(reason: 'modelNotReady');
        }
        if (event.error != null) _errorCode = event.error!.code;
      case VisionGeometryEvent():
        final current = _geometry ?? _candidateGeometry ?? _previousGeometry;
        if (_model != VisionState.ready ||
            event.geometryId <= _geometryFloor ||
            (current != null && event.geometryId < current.geometryId)) {
          _reject(_model != VisionState.ready ? 'modelNotReady' : 'oldGeometry',
              event);
          _count(_VisionCount.staleOrOutOfOrder);
          return;
        }
        if (_changingGeometry) {
          _candidateGeometry = event;
        } else {
          if (event.geometryId != current?.geometryId) {
            _clearResult(reason: 'geometryChanged');
            timeline?.note('geometry', 'geometryChanged', geometry: event);
          }
          _geometry = event;
        }
      case VisionResultEvent():
        if (_model != VisionState.ready ||
            event.geometryId != _geometry?.geometryId ||
            event.frameId <= _lastResultFrame) {
          _reject(
              _model != VisionState.ready
                  ? 'modelNotReady'
                  : event.geometryId != _geometry?.geometryId
                      ? 'oldGeometry'
                      : 'frameOrder',
              event);
          _count(_VisionCount.staleOrOutOfOrder);
          return;
        }
        _acceptResult(event, received, distanceReceipt);
    }
    _lastSequence = event.header.eventSeq;
  }

  void _acceptResult(VisionResultEvent event, Duration received,
      _DistanceReceipt? distanceReceipt) {
    final status = event.status;
    if (status == VisionResultStatus.skipped) {
      _reject('skipped', event);
      _lastStatus = status;
      return;
    }
    if (status == VisionResultStatus.inferenceFailed) {
      _lastResultFrame = event.frameId;
      _diagnose('result', 'inferenceFailed', event: event);
      _clearResult(
          phase: VisionResultPhase.failed,
          reason: 'inferenceFailed',
          evidenceFrame: event);
      _lastStatus = status;
      _errorCode = event.error!.code;
      _count(_VisionCount.inferenceFailed);
      return;
    }
    final age = Duration(
        milliseconds: event.header.emittedAtMs - event.frameReceivedAtMs);
    final remaining = resultLifetime - age - (_elapsed() - received);
    _nativeAges.addLast(age.inMilliseconds);
    if (_nativeAges.length > 40) _nativeAges.removeFirst();
    _latestPerformance = {
      ..._timing(event),
      'ageAtFlutterValidationMs':
          age.inMilliseconds + (_elapsed() - received).inMilliseconds,
    };
    _count(_VisionCount.successfulResultCount);
    _count(event.subjects!.isEmpty
        ? _VisionCount.noPersonResultCount
        : _VisionCount.personResultCount);
    if (status == VisionResultStatus.partial)
      _count(_VisionCount.partialResultCount);
    _firstSuccess ??= event;
    _samples.addLast((received, event.inferenceMs!));
    if (_samples.length > 40) _samples.removeFirst();
    if (remaining <= Duration.zero) {
      _count(_VisionCount.expiredOnArrival);
      _diagnose('discard', 'expiredOnArrival',
          event: event,
          retained: _result != null && event.subjects!.isNotEmpty,
          knownAgeMs: (resultLifetime - remaining).inMilliseconds);
      // A successful empty frame also invalidates a previous person.
      if (event.subjects!.isEmpty) {
        _lastResultFrame = event.frameId;
        _clearResult(
            phase: VisionResultPhase.noPerson, reason: 'expiredEmptyResult');
        _lastStatus = status;
      } else if (_result == null) {
        _phase = VisionResultPhase.expired;
        timeline?.displayReason = 'expiredOnArrival';
      }
      return;
    }
    _lastResultFrame = event.frameId;
    _lastSuccessFrame = event.frameId;
    if (timeline != null) {
      final reason = event.subjects!.isEmpty
          ? 'noPerson'
          : status == VisionResultStatus.partial
              ? 'partial'
              : 'person';
      _diagnose('result', reason,
          event: event,
          ordinary: reason == 'person',
          knownAgeMs: (resultLifetime - remaining).inMilliseconds);
      timeline!.displayReason = reason;
    }
    _clearResult(
        reason: event.subjects!.isEmpty ? 'noPerson' : null,
        replacingResult: true);
    _result = event;
    final deadline = received + resultLifetime - age;
    _resultDeadline = deadline;
    if (_guidance case final tracker?) {
      final now = _elapsed();
      if (now >= deadline) {
        tracker.invalidate(GuidanceReason.expired);
        _resetGuidanceRecovery();
      } else {
        final validity = _poseValidityAt(now);
        void observe(GuidanceEligibilityTracker target,
                {bool allowFullBodyEvidence = true}) =>
            target.observe(
              frame: event,
              sessionId: _sessionId!,
              geometryId: _geometry!.geometryId,
              validity: validity,
              receipt: received,
              now: now,
              deadline: deadline,
              allowFullBodyEvidence: allowFullBodyEvidence,
            );
        observe(tracker);
        _observeGuidanceRecovery(
            event, validity, tracker.snapshot(now), now, observe);
      }
      recordGuidanceEligibility();
      _observeGuidanceEvidence(now,
          frame: now < deadline ? event : null,
          distanceReceipt: distanceReceipt,
          source: now < deadline ? 'newFrame' : 'expiredFrame');
    }
    _lastStatus = status;
    _phase = status == VisionResultStatus.partial
        ? VisionResultPhase.partial
        : event.subjects!.isEmpty
            ? VisionResultPhase.noPerson
            : VisionResultPhase.person;
    _expiry = Timer(remaining, () {
      _count(_VisionCount.expiredByTimer);
      if (timeline != null)
        _diagnose('expiry', 'timer',
            event: event,
            knownAgeMs: (age + (_elapsed() - received)).inMilliseconds);
      _clearResult(phase: VisionResultPhase.expired, reason: 'timer');
      notifyListeners();
    });
  }

  void _observeGuidanceRecovery(
      VisionResultEvent event,
      PoseValidity validity,
      GuidanceEligibility candidate,
      Duration now,
      void Function(GuidanceEligibilityTracker, {bool allowFullBodyEvidence})
          observe) {
    if (candidate.position.frames == 0) {
      _resetGuidanceRecovery();
      return;
    }
    if (!identical(candidate.evidenceFrame, event)) return;
    final veto = GuidanceAdmission.geometryVeto(validity.guidanceGeometry);
    if (veto.position != null) {
      _recoverGuidancePosition = true;
      (_guidanceRecovery ??= GuidanceEligibilityTracker())
          .invalidate(GuidanceReason.inconsistentPose);
      return;
    }
    if (veto.fullBody != null) {
      _guidanceRecovery ??= GuidanceEligibilityTracker();
    }
    final recovery = _guidanceRecovery;
    if (recovery == null) return;
    observe(recovery, allowFullBodyEvidence: veto.fullBody == null);
    final clean = recovery.snapshot(now);
    if (clean.position.state == GuidanceState.confirmed) {
      _recoverGuidancePosition = false;
    }
    if (!_recoverGuidancePosition &&
        (clean.fullBody.state == GuidanceState.confirmed ||
            candidate.fullBody.frames == 0)) {
      _resetGuidanceRecovery();
    }
  }

  void _resetGuidanceRecovery() {
    _guidanceRecovery = null;
    _recoverGuidancePosition = false;
  }

  void _clearResult(
      {VisionResultPhase phase = VisionResultPhase.waiting,
      String? reason,
      GuidanceReason? guidanceReason,
      VisionResultEvent? evidenceFrame,
      String? evidenceReason,
      bool replacingResult = false}) {
    final clearedFrame = _result;
    if (!replacingResult) {
      _resetGuidanceRecovery();
      _guidance?.invalidate(guidanceReason ??
          switch (reason) {
            'timer' || 'expiredEmptyResult' => GuidanceReason.expired,
            'geometryChanged' => GuidanceReason.geometryChanged,
            'modelNotReady' ||
            'inferenceFailed' =>
              GuidanceReason.modelUnavailable,
            _ => GuidanceReason.awaitingEvidence,
          });
    }
    if (reason != null && timeline != null) {
      timeline!.displayReason = reason;
      if (_result?.subjects?.isNotEmpty == true) {
        _diagnose('resultCleared', reason, event: _result);
      }
    }
    _expiry?.cancel();
    _expiry = null;
    _result = null;
    timeline?.distanceMeasurements.clearCurrent();
    _resultDeadline = null;
    _validityKey = null;
    _validity = null;
    _lastStatus = null;
    _phase = phase;
    if (!replacingResult && clearedFrame != null) {
      _recordGuidanceEligibility(clearedFrame);
    }
    if (!replacingResult) {
      _observeGuidanceEvidence(_elapsed(),
          frame: evidenceFrame,
          clearedGeometryId: clearedFrame?.geometryId,
          source: reason == 'timer'
              ? 'timer'
              : evidenceFrame != null
                  ? 'newFrame'
                  : reason == 'expiredEmptyResult'
                      ? 'expiredFrame'
                      : 'boundary',
          reason: evidenceReason ?? reason ?? guidanceReason?.name);
    }
  }

  void _observeGuidanceEvidence(Duration now,
      {VisionResultEvent? frame,
      _DistanceReceipt? distanceReceipt,
      int? clearedGeometryId,
      String source = 'newFrame',
      String? reason}) {
    final trace = timeline;
    if (trace == null) return;
    final eligibility = _guidance!.snapshot(now);
    final admission = _admissionAt(eligibility, now);
    final validity = _poseValidityAt(now);
    trace.guidanceEvidence.observe(
        round: trace.round,
        sessionAlias: trace.sessionAlias,
        tMs: trace.nowMs,
        eligibility: eligibility,
        admission: admission,
        validity: validity,
        geometry: _geometry,
        frame: frame,
        clearedGeometryId: clearedGeometryId,
        source: source,
        reason: reason);
    final geometry = _geometry;
    final sessionAlias = trace.sessionAlias;
    if (distanceReceipt != null &&
        distanceReceipt.round == trace.round &&
        frame != null &&
        geometry != null &&
        sessionAlias != null) {
      trace.distanceMeasurements.add(VisionDistanceRecord(
          round: trace.round,
          tMs: distanceReceipt.tMs,
          sessionAlias: sessionAlias,
          frame: frame,
          geometry: geometry,
          zoom: trace.zoom,
          pose: validity,
          eligibility: eligibility,
          admission: admission));
    }
  }

  Map<String, Object?> diagnostics({
    bool includeGuidanceEvidence = false,
    bool includeDistanceHistory = false,
  }) =>
      {
        'diagnosticVersion': 1,
        'buildStage': const String.fromEnvironment('VISION_BUILD_STAGE',
            defaultValue: 'W05.5-C1'),
        if (timeline != null) 'timeline': timeline!.export(),
        if (timeline != null) 'poseValidity': poseValidity.toJson(),
        if (guidanceEligibility case final eligibility?)
          'guidanceEligibility': eligibility.toJson(),
        if (timeline != null) 'guidanceAdmission': guidanceAdmission.toJson(),
        if (timeline != null)
          'guidanceEvidence': timeline!.guidanceEvidence
              .export(includeRecords: includeGuidanceEvidence),
        if (timeline case final trace?)
          'distanceMeasurement': trace.distanceMeasurements.export(
              round: trace.round,
              current: currentDistanceMeasurement,
              includeRecords: includeDistanceHistory),
        'appVersion': const String.fromEnvironment('APP_VERSION',
            defaultValue: 'unknown'),
        'sessionId': _sessionId,
        'modelState': model.name,
        'resultPhase': phase.name,
        'lastStatus': lastStatus?.name,
        'personCount': personCount,
        'validPointCount': validPointCount,
        'lastValidFrameId': _lastSuccessFrame,
        'state': _state == null ? null : _stateData(_state!),
        'geometry': _geometry == null ? null : _geometryData(_geometry!),
        'currentResult': _result == null ? null : _resultData(_result!),
        'firstSuccessfulInference':
            _firstSuccess == null ? null : _timing(_firstSuccess!),
        'lastInferenceMs': lastInferenceMs,
        'averageInferenceMs': averageInferenceMs,
        'receivedSuccessHz': receivedHz,
        'recentErrorCode': errorCode,
        'counts': _counts(_lifetimeCounts),
        'latestPerformance': _latestPerformance,
        'nativeReceiveToEmitWindowMs': _nativeAgeSummary(),
        'sessionStartedAtMonotonicMs': _sessionStartedAt?.inMilliseconds,
        'sessionDurationMs': _sessionStartedAt == null
            ? null
            : (_elapsed() - _sessionStartedAt!).inMilliseconds,
        'sessionCounts':
            _sessionStartedAt == null ? null : _counts(_sessionCounts),
        'timeBasis': {
          'native': 'Android elapsedRealtime milliseconds',
          'receiveRate': 'Dart monotonic receipt, last 3 seconds',
          'resultLifetimeMs': resultLifetime.inMilliseconds,
          'channelDelayMs': null,
          'previewFps': null,
        },
      };

  @override
  void dispose() {
    timeline?.guidanceEvidence.resetRound();
    timeline?.distanceMeasurements.resetRound();
    _guidance?.invalidate(GuidanceReason.modelUnavailable);
    _expiry?.cancel();
    super.dispose();
  }

  Map<String, int>? _nativeAgeSummary() {
    if (_nativeAges.isEmpty) return null;
    final sorted = _nativeAges.toList()..sort();
    int percentile(double p) => sorted[(sorted.length * p).ceil() - 1];
    return {
      'sampleCount': sorted.length,
      'p50': percentile(.5),
      'p90': percentile(.9),
      'p95': percentile(.95),
      'max': sorted.last
    };
  }
}

extension on Stopwatch {
  Duration Function() get elapsedReader => () => elapsed;
}

Map<String, Object?> _stateData(VisionStateEvent state) {
  final caps = state.capabilities;
  return {
    'state': state.state.name,
    'eventSeq': state.header.eventSeq,
    'emittedAtMs': state.header.emittedAtMs,
    if (caps != null)
      'capabilities': {
        'maxSubjects': caps.maxSubjects,
        'poses': caps.poses,
        'tracking': caps.tracking,
        'keypointNames': caps.keypointNames,
        'boxSources': caps.boxSources.map((s) => s.name).toList(),
      },
  };
}

List<num> _edges(VisionRect<num> box) =>
    [box.left, box.top, box.right, box.bottom];

Map<String, Object?> _geometryData(VisionGeometryEvent value) => {
      'geometryId': value.geometryId,
      'eventSeq': value.header.eventSeq,
      'lens': value.lens.name,
      'aspectRatio': switch (value.aspectRatio) {
        VisionAspectRatio.fourThree => '4:3',
        VisionAspectRatio.square => '1:1',
        VisionAspectRatio.sixteenNine => '16:9',
      },
      'analysisSizePx': [
        value.analysisSizePx.width,
        value.analysisSizePx.height
      ],
      'analysisCropPx': _edges(value.analysisCropPx),
      'rotationDegrees': value.rotationDegrees,
      'space': 'upright_crop_normalized',
      'previewMirrored': value.previewMirrored,
      'previewSizePx': [value.previewSizePx.width, value.previewSizePx.height],
      'contentRectPx': _edges(value.contentRectPx),
      'toPreviewPx': value.toPreviewPx,
    };

Map<String, Object?> _timing(VisionResultEvent value) => {
      'geometryId': value.geometryId,
      'eventSeq': value.header.eventSeq,
      'frameId': value.frameId,
      'frameReceivedAtMs': value.frameReceivedAtMs,
      'completedAtMs': value.completedAtMs,
      'emittedAtMs': value.header.emittedAtMs,
      'capturedAtMs': value.capturedAtMs,
      'inferenceMs': value.inferenceMs,
      if (value.performance.isNotEmpty) 'performance': value.performance,
      'nativeReceiveToEmitMs':
          value.header.emittedAtMs - value.frameReceivedAtMs,
    };

Map<String, Object?> _resultData(VisionResultEvent value) => {
      ..._timing(value),
      'status': value.status.name,
      'subjects': value.subjects?.map((subject) {
        final box = subject.box;
        return {
          if (box != null) 'box': _edges(box),
          if (box != null) 'boxSource': subject.boxSource!.name,
          'keypoints': subject.keypoints.map((point) {
            final position = point.position;
            return {
              'name': point.name,
              'valid': point.valid,
              if (position != null) 'x': position.x,
              if (position != null) 'y': position.y,
            };
          }).toList(),
        };
      }).toList(),
    };
