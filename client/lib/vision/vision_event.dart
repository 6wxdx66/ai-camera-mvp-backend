enum VisionEventType { state, geometry, result }

enum VisionState {
  uninitialized,
  loading,
  ready,
  unsupported,
  initFailed,
  stopped
}

enum VisionResultStatus { ok, partial, skipped, inferenceFailed }

enum VisionLens { back, front }

enum VisionAspectRatio { fourThree, square, sixteenNine }

enum VisionCoordinateSpace { uprightCropNormalized }

enum VisionBoxSource { detector, poseDerived }

enum VisionOcclusion { partial, none }

final class VisionEventHeader {
  const VisionEventHeader({
    required this.version,
    required this.sessionId,
    required this.eventSeq,
    required this.emittedAtMs,
  });

  final int version, eventSeq, emittedAtMs;
  final String sessionId;
}

sealed class VisionEvent {
  const VisionEvent(this.header);

  final VisionEventHeader header;
  VisionEventType get type;
}

final class VisionStateEvent extends VisionEvent {
  const VisionStateEvent(
    super.header, {
    required this.state,
    this.capabilities,
    this.error,
  });

  @override
  VisionEventType get type => VisionEventType.state;
  final VisionState state;
  final VisionCapabilities? capabilities;
  final VisionError? error;
}

final class VisionCapabilities {
  VisionCapabilities({
    required this.maxSubjects,
    required this.poses,
    required Iterable<String> keypointNames,
    required Iterable<VisionBoxSource> boxSources,
    required this.tracking,
  })  : keypointNames = List.unmodifiable(keypointNames),
        boxSources = List.unmodifiable(boxSources);

  final int maxSubjects;
  final bool poses, tracking;
  final List<String> keypointNames;
  final List<VisionBoxSource> boxSources;
}

final class VisionError {
  const VisionError(this.code, {this.retryable, this.detail});

  final String code;
  final bool? retryable;
  final String? detail;
}

final class VisionPixelSize {
  const VisionPixelSize(this.width, this.height);

  final int width, height;
}

final class VisionRect<T extends num> {
  const VisionRect(this.left, this.top, this.right, this.bottom);

  final T left, top, right, bottom;
}

final class VisionPoint {
  const VisionPoint(this.x, this.y);

  final double x, y;
}

final class VisionGeometryEvent extends VisionEvent {
  VisionGeometryEvent(
    super.header, {
    required this.geometryId,
    required this.lens,
    required this.aspectRatio,
    required this.analysisSizePx,
    required this.analysisCropPx,
    required this.rotationDegrees,
    required this.space,
    required this.previewMirrored,
    required this.previewSizePx,
    required this.contentRectPx,
    required Iterable<double> toPreviewPx,
  }) : toPreviewPx = List.unmodifiable(toPreviewPx);

  @override
  VisionEventType get type => VisionEventType.geometry;
  final int geometryId, rotationDegrees;
  final VisionLens lens;
  final VisionAspectRatio aspectRatio;
  final VisionCoordinateSpace space;
  final VisionPixelSize analysisSizePx, previewSizePx;
  final VisionRect<int> analysisCropPx;
  final VisionRect<double> contentRectPx;
  final bool previewMirrored;

  /// Row-major matrix from upright crop coordinates to PreviewView pixels.
  final List<double> toPreviewPx;
}

final class VisionResultEvent extends VisionEvent {
  VisionResultEvent(
    super.header, {
    required this.geometryId,
    required this.frameId,
    required this.frameReceivedAtMs,
    required this.completedAtMs,
    required this.status,
    Iterable<VisionSubject>? subjects,
    this.capturedAtMs,
    this.inferenceMs,
    this.performance = const {},
    this.error,
  }) : subjects = subjects == null ? null : List.unmodifiable(subjects);

  @override
  VisionEventType get type => VisionEventType.result;
  final int geometryId, frameId, frameReceivedAtMs, completedAtMs;
  final int? capturedAtMs;
  final VisionResultStatus status;

  /// An empty list is an analyzed frame with no subjects. Null is no result.
  final List<VisionSubject>? subjects;
  final double? inferenceMs;
  final Map<String, int> performance;
  final VisionError? error;
}

final class VisionSubject {
  VisionSubject({
    required this.subjectId,
    this.trackingId,
    this.box,
    this.boxSource,
    this.detectionConfidence,
    required Iterable<VisionKeypoint> keypoints,
    this.occlusion,
    Iterable<String>? qualityFlags,
  })  : keypoints = List.unmodifiable(keypoints),
        qualityFlags =
            qualityFlags == null ? null : List.unmodifiable(qualityFlags);

  final String subjectId;
  final String? trackingId;
  final VisionRect<double>? box;
  final VisionBoxSource? boxSource;
  final double? detectionConfidence;
  final List<VisionKeypoint> keypoints;
  final VisionOcclusion? occlusion;
  final List<String>? qualityFlags;
}

final class VisionKeypoint {
  const VisionKeypoint({
    required this.name,
    required this.valid,
    this.position,
    this.confidence,
    this.visibility,
  });

  /// This anatomical name is independent of the preview's display direction.
  final String name;
  final bool valid;
  final VisionPoint? position;
  final double? confidence, visibility;
}
