import 'dart:collection';

import 'guidance_admission.dart';
import 'guidance_eligibility.dart';
import 'pose_validity.dart';
import 'vision_event.dart';

/// Retains references to immutable RAW samples. Point serialization is deferred
/// to the user-initiated document snapshot.
class GuidanceEvidenceRecorder {
  GuidanceEvidenceRecorder({this.capacity = 12}) : assert(capacity > 0);

  final int capacity;
  final _records = Queue<_EvidenceRecord>();
  final _position = _CapabilityHistory('position');
  final _fullBody = _CapabilityHistory('fullBody');
  int _nextId = 0, _triggers = 0, _overwritten = 0;
  int _coalesced = 0;
  (int?, int)? _nativeScope;
  int? _nativeOrigin, _nativeLatest;

  void resetRound() {
    _records.clear();
    _nextId = _triggers = _overwritten = _coalesced = 0;
    _nativeScope = _nativeOrigin = _nativeLatest = null;
    for (final history in [_position, _fullBody]) {
      // Preserve only current booleans so a carried confirmation cannot be
      // mistaken for an in-round transition.
      history.resetRound();
    }
  }

  void observe({
    required int round,
    required int? sessionAlias,
    required int tMs,
    required GuidanceEligibility eligibility,
    required GuidanceAdmission admission,
    required PoseValidity validity,
    VisionGeometryEvent? geometry,
    VisionResultEvent? frame,
    int? clearedGeometryId,
    String source = 'newFrame',
    String? reason,
  }) {
    _Sample? sample;
    if (frame != null) {
      final scope = (sessionAlias, frame.geometryId);
      if (_nativeScope != scope) {
        _nativeScope = scope;
        _nativeOrigin = frame.frameReceivedAtMs;
        _nativeLatest = null;
      }
      final previous = _nativeLatest;
      if (previous == null || frame.frameReceivedAtMs > previous) {
        _nativeLatest = frame.frameReceivedAtMs;
        sample = _Sample(frame, geometry, validity, tMs,
            frame.frameReceivedAtMs - _nativeOrigin!);
      }
    } else if (source == 'boundary') {
      _nativeScope = _nativeOrigin = _nativeLatest = null;
    }
    final contributes =
        frame != null && identical(eligibility.evidenceFrame, frame);
    final position = _position.update(eligibility.position,
        admission.wouldAdmitPosition, contributes ? sample : null);
    final fullBody = _fullBody.update(eligibility.fullBody,
        admission.wouldAdmitFullBody, contributes ? sample : null);
    final changes = [
      if (position != null) position,
      if (fullBody != null) fullBody
    ];
    if (changes.isEmpty) return;
    _triggers++;
    final details = <String, Object?>{
      'round': round,
      'sessionAlias': sessionAlias,
      'geometryId':
          frame?.geometryId ?? clearedGeometryId ?? geometry?.geometryId,
      'frameId': sample?.frameId,
      'tMs': tMs,
      'source': source,
      'reason': reason ?? eligibility.lastReset.name,
      if (frame != null && sample == null)
        'missingFrameReason': 'nativeTimeOrder',
    };
    _EvidenceRecord recordChanges(List<_Change> selected) => _EvidenceRecord(
        ++_nextId,
        details,
        selected,
        sample,
        GuidanceEligibility(
            eligibility.position, eligibility.fullBody, eligibility.lastReset),
        admission,
        validity);

    // Attach losses to the retained confirmation when possible. The keys
    // bound the number of loss entries per group even if admission oscillates.
    final standalone = <_Change>[];
    for (final change in changes) {
      final id = change.history.confirmationId;
      final prior = _records.where((record) => record.id == id).firstOrNull;
      if (!change.confirmedNow && prior != null) {
        final keys = change.kinds
            .map((kind) => (change.history.name, kind))
            .where((key) => !prior.related.containsKey(key))
            .toList();
        if (keys.isEmpty) {
          _coalesced++;
        } else {
          final event = recordChanges([change]);
          for (final key in keys) {
            prior.related[key] = event;
          }
        }
      } else {
        standalone.add(change);
      }
    }
    if (standalone.isEmpty) return;
    final record = recordChanges(standalone);
    for (final change in standalone.where((change) => change.confirmedNow)) {
      change.history.confirmationId = record.id;
      change.history.confirmedAt = tMs;
    }
    if (_records.length == capacity) {
      _records.removeFirst();
      _overwritten++;
    }
    _records.addLast(record);
  }

  Map<String, Object?> export({bool includeRecords = false}) => {
        'capacity': capacity,
        'triggerCount': _triggers,
        'retained': _records.length,
        'overwritten': _overwritten,
        'coalescedRelated': _coalesced,
        if (includeRecords)
          'records': _records.map((record) => record.toJson()).toList(),
      };
}

class _CapabilityHistory {
  _CapabilityHistory(this.name);
  final String name;
  final samples = Queue<_Sample>();
  bool confirmed = false, admitted = false, confirmedThisRound = false;
  int? confirmationId, confirmedAt;

  void resetRound() {
    samples.clear();
    confirmationId = confirmedAt = null;
    confirmedThisRound = confirmed;
  }

  _Change? update(GuidanceCapability candidate, bool allows, _Sample? sample) {
    if (candidate.frames == 0 || (candidate.frames == 1 && sample != null)) {
      samples.clear();
    }
    if (sample != null && candidate.frames > 0) {
      if (samples.length == 3) samples.removeFirst();
      samples.addLast(sample);
    }
    final next = candidate.state == GuidanceState.confirmed;
    final confirmedNow = next && !confirmed;
    final kinds = [
      if (confirmedNow) confirmedThisRound ? 'reconfirmed' : 'confirmed',
      if (confirmed && !next) 'candidateRevoked',
      if (next && !allows && (!confirmed || admitted)) 'candidateDenied',
      if (admitted && !allows) 'admissionRevoked',
    ];
    if (confirmedNow) confirmedThisRound = true;
    confirmed = next;
    admitted = allows;
    if (kinds.isEmpty) return null;
    return _Change(
        this,
        confirmedNow,
        kinds,
        candidate,
        confirmedNow ? samples.toList() : const [],
        confirmationId,
        confirmedAt);
  }
}

class _Change {
  _Change(this.history, this.confirmedNow, this.kinds, this.candidate,
      this.samples, this.priorId, this.priorTime);
  final _CapabilityHistory history;
  final bool confirmedNow;
  final List<String> kinds;
  final GuidanceCapability candidate;
  final List<_Sample> samples;
  final int? priorId, priorTime;

  Map<String, Object?> toJson(int tMs) => {
        'capability': history.name,
        'types': List.of(kinds),
        'contributionCount': candidate.frames,
        'spanMs': candidate.spanMs,
        'contributionFrameIds':
            samples.map((sample) => sample.frameId).toList(),
        if (confirmedNow) ...{
          'contributionsOmitted': candidate.frames - samples.length,
          if (samples.length < candidate.frames)
            'missingReason': samples.length == 3
                ? 'lastThreeOnly'
                : 'contributionsBeforeRoundOrUnavailable',
        } else ...{
          'confirmationId': priorId,
          'durationMs': priorTime == null ? null : tMs - priorTime!,
          if (priorId == null) 'missingReason': 'confirmationOutsideRound',
        },
      };
}

class _EvidenceRecord {
  _EvidenceRecord(this.id, this.details, this.changes, this.observation,
      this.eligibility, this.admission, this.validity);
  final int id;
  final Map<String, Object?> details;
  final List<_Change> changes;
  final _Sample? observation;
  final GuidanceEligibility eligibility;
  final GuidanceAdmission admission;
  final PoseValidity validity;
  final related = <(String, String), _EvidenceRecord>{};

  Map<String, Object?> toJson() => {
        'id': id,
        ...details,
        'eligibility': eligibility.toJson(),
        'admission': admission.toJson(),
        'poseValidity': validity.toJson(),
        'changes': changes
            .map((change) => change.toJson(details['tMs'] as int))
            .toList(),
        'frames': {
          if (observation != null) observation!,
          for (final change in changes) ...change.samples,
        }.map((sample) => sample.toJson()).toList(),
        if (related.isNotEmpty)
          'related':
              related.values.toSet().map((event) => event.toJson()).toList(),
      };
}

class _Sample {
  _Sample(VisionResultEvent frame, VisionGeometryEvent? geometry, this.validity,
      this.tMs, this.nativeOffsetMs)
      : frameId = frame.frameId,
        debugPoints = frame.debugPoints,
        keypoints = frame.subjects?.length == 1
            ? frame.subjects!.single.keypoints
            : null,
        crop = geometry?.analysisCropPx,
        rotation = geometry?.rotationDegrees,
        space = geometry?.space,
        lens = geometry?.lens,
        aspectRatio = geometry?.aspectRatio;
  final int frameId;
  final VisionDebugPoints? debugPoints;
  final List<VisionKeypoint>? keypoints;
  final VisionRect<int>? crop;
  final int? rotation;
  final VisionCoordinateSpace? space;
  final VisionLens? lens;
  final VisionAspectRatio? aspectRatio;
  final PoseValidity validity;
  final int tMs, nativeOffsetMs;

  Map<String, Object?> toJson() {
    final crop = this.crop;
    final swap = rotation == 90 || rotation == 270;
    final debug = debugPoints;
    final points = debug?.points;
    final hasNativePoints = points != null && points.isNotEmpty;
    return {
      'frameId': frameId,
      'tMs': tMs,
      'nativeReceiveOffsetMs': nativeOffsetMs,
      if (crop != null)
        'uprightCropSizePx': swap
            ? [crop.bottom - crop.top, crop.right - crop.left]
            : [crop.right - crop.left, crop.bottom - crop.top],
      'rotationDegrees': rotation,
      'space': space?.name,
      'lens': lens?.name,
      'aspectRatio': aspectRatio?.name,
      'poseValidity': validity.toJson(),
      'nativeValidCount': keypoints?.where((point) => point.valid).length,
      'pointSource': hasNativePoints
          ? 'nativeDebug'
          : keypoints != null
              ? 'businessKeypoints'
              : 'unavailable',
      if (debug != null) ...{
        'nativeDebugPointCount': debug.points.length,
        'nativeDebugIssues': debug.issues.map((issue) => issue.name).toList(),
      },
      'keypoints': hasNativePoints
          ? points
              .map((point) => {
                    'name': point.name,
                    'valid': point.valid,
                    'x': point.position?.x,
                    'y': point.position?.y,
                    'inFrameLikelihood': point.inFrameLikelihood,
                    'pointState': point.pointState.name,
                  })
              .toList()
          : keypoints
              ?.map((point) => {
                    'name': point.name,
                    'valid': point.valid,
                    'x': point.position?.x,
                    'y': point.position?.y,
                  })
              .toList(),
      if (!hasNativePoints && keypoints == null)
        'missingReason': 'noSingleSubject',
    };
  }
}
