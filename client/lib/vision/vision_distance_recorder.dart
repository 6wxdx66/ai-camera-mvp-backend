import 'dart:collection';

import 'guidance_admission.dart';
import 'guidance_eligibility.dart';
import 'pose_validity.dart';
import 'vision_distance_measurement.dart';
import 'vision_event.dart';

/// Scalar snapshot only. Does not retain a frame, landmarks or session ID.
class VisionDistanceRecord {
  VisionDistanceRecord({
    required this.round,
    required this.tMs,
    required this.sessionAlias,
    required VisionResultEvent frame,
    required VisionGeometryEvent geometry,
    required double? zoom,
    required PoseValidity pose,
    required GuidanceEligibility eligibility,
    required GuidanceAdmission admission,
  })  : frameId = frame.frameId,
        geometryId = frame.geometryId,
        nativeReceivedAtMs = frame.frameReceivedAtMs,
        lens = geometry.lens,
        aspectRatio = geometry.aspectRatio,
        zoom = zoom != null && zoom.isFinite && zoom > 0 ? zoom : null,
        poseState = pose.state,
        poseReasons = pose.reasons,
        candidateState = eligibility.fullBody.state,
        candidateReason = eligibility.fullBody.reason,
        wouldAdmit = admission.wouldAdmitFullBody,
        admissionReason = admission.fullBody.reason,
        measurement = pose.distanceMeasurement ??
            VisionDistanceMeasurement.unavailable(
                pose.reasons.firstOrNull?.name ?? 'projectionUnavailable');

  final int round, tMs, sessionAlias, geometryId, frameId, nativeReceivedAtMs;
  final VisionLens lens;
  final VisionAspectRatio aspectRatio;
  final double? zoom;
  final PoseValidityState poseState;
  final Set<PoseValidityReason> poseReasons;
  final GuidanceState candidateState;
  final GuidanceReason candidateReason;
  final bool wouldAdmit;
  final GuidanceAdmissionReason admissionReason;
  final VisionDistanceMeasurement measurement;

  Map<String, Object?> toJson() => {
        'round': round,
        'tMs': tMs,
        'sessionAlias': sessionAlias,
        'geometryId': geometryId,
        'frameId': frameId,
        'nativeReceivedAtMs': nativeReceivedAtMs,
        'lens': lens.name,
        'aspectRatio': switch (aspectRatio) {
          VisionAspectRatio.fourThree => '4:3',
          VisionAspectRatio.square => '1:1',
          VisionAspectRatio.sixteenNine => '16:9',
        },
        'zoom': zoom,
        ...measurement.toJson(),
        'poseState': poseState.name,
        'poseReasons': poseReasons.map((reason) => reason.name).toList(),
        'fullBodyCandidateState': candidateState.name,
        'fullBodyCandidateReason': candidateReason.name,
        'wouldAdmitFullBody': wouldAdmit,
        'fullBodyAdmissionReason': admissionReason.name,
        'formalEnabled': GuidanceAdmission.formalEnabled,
      };
}

/// Independent history for the current Debug round.
class VisionDistanceRecorder {
  VisionDistanceRecorder({this.capacity = 300}) : assert(capacity > 0);

  final int capacity;
  final _records = Queue<VisionDistanceRecord>();
  int _overwritten = 0, _observed = 0, _measured = 0, _measuredC = 0;
  int? _firstMeasured, _lastMeasured;
  VisionDistanceRecord? _current;

  VisionDistanceRecord? get current => _current;

  void add(VisionDistanceRecord record) {
    if (_records.length == capacity) {
      _records.removeFirst();
      _overwritten++;
    }
    _current = record;
    _records.addLast(record);
    _observed++;
    if (record.measurement.hasMeasurement) {
      _measured++;
      _firstMeasured ??= record.tMs;
      _lastMeasured = record.tMs;
    }
    if (record.measurement.c.ratio != null) _measuredC++;
  }

  void clearCurrent() => _current = null;

  void resetRound() {
    clearCurrent();
    _records.clear();
    _overwritten = _observed = _measured = _measuredC = 0;
    _firstMeasured = _lastMeasured = null;
  }

  Map<String, Object?> export({
    required int round,
    required VisionDistanceRecord? current,
    bool includeRecords = false,
  }) =>
      {
        'version': 1,
        'round': round,
        'coordinateUnit': 'nativePreviewPx',
        'clock': 'Dart monotonic receipt ms since round start',
        'nativeClock': 'Android elapsedRealtime ms',
        'capacity': capacity,
        'recordCount': _records.length,
        'overwrittenCount': _overwritten,
        'observedCount': _observed,
        'measurementCount': _measured,
        'missingCount': _observed - _measured,
        'cMeasurementCount': _measuredC,
        'firstMeasurementTMs': _firstMeasured,
        'lastMeasurementTMs': _lastMeasured,
        'current': current?.toJson(),
        if (includeRecords)
          'records': _records.map((row) => row.toJson()).toList(),
      };
}
