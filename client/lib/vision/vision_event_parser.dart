import 'vision_event.dart';

sealed class VisionParseResult {
  const VisionParseResult();
}

final class VisionParsed extends VisionParseResult {
  const VisionParsed(this.event);

  final VisionEvent event;
}

enum VisionIgnoreReason { nonVisionEvent, unknownVisionType }

final class VisionIgnored extends VisionParseResult {
  const VisionIgnored(this.reason);

  final VisionIgnoreReason reason;
}

final class VisionUnsupportedVersion extends VisionParseResult {
  const VisionUnsupportedVersion(this.version);

  final int version;
}

enum VisionParseIssue { required, type, range, inconsistent, duplicate }

final class VisionMalformed extends VisionParseResult {
  const VisionMalformed(this.path, this.issue);

  /// Diagnostic path only. The original payload is not retained.
  final String path;
  final VisionParseIssue issue;
}

/// Stateless parser for the v1 vision wire format.
VisionParseResult parseVisionEvent(Object? message,
    {bool includeDebugPoints = true}) {
  if (message is! Map<Object?, Object?>) {
    return const VisionIgnored(VisionIgnoreReason.nonVisionEvent);
  }
  final type = message['type'];
  if (type is! String || !type.startsWith('vision.')) {
    return const VisionIgnored(VisionIgnoreReason.nonVisionEvent);
  }
  final kind = switch (type) {
    'vision.state' => VisionEventType.state,
    'vision.geometry' => VisionEventType.geometry,
    'vision.result' => VisionEventType.result,
    _ => null,
  };
  if (kind == null) {
    return const VisionIgnored(VisionIgnoreReason.unknownVisionType);
  }
  final root = _Field(message, r'$');
  try {
    final version = root['version'].integer();
    if (version != 1) return VisionUnsupportedVersion(version);
    final header = VisionEventHeader(
      version: version,
      sessionId: root['sessionId'].string(),
      eventSeq: root['eventSeq'].integer(),
      emittedAtMs: root['emittedAtMs'].integer(),
    );
    return VisionParsed(switch (kind) {
      VisionEventType.state => _state(root, header),
      VisionEventType.geometry => _geometry(root, header),
      VisionEventType.result => _result(root, header, includeDebugPoints),
    });
  } on _InvalidField catch (error) {
    return VisionMalformed(error.path, error.issue);
  }
}

VisionStateEvent _state(_Field root, VisionEventHeader header) {
  final state = root['state'].enumeration(VisionState.values);
  final capabilities = root['capabilities'];
  final error = root['error'];
  return VisionStateEvent(
    header,
    state: state,
    capabilities: state == VisionState.ready
        ? _capabilities(capabilities)
        : capabilities.optional(_capabilities),
    error: state == VisionState.initFailed
        ? _error(error)
        : error.optional(_error),
  );
}

VisionCapabilities _capabilities(_Field field) => VisionCapabilities(
      maxSubjects: field['maxSubjects'].integer(min: 1),
      poses: field['poses'].boolean(),
      keypointNames: field['keypointNames'].array((item) => item.string()),
      boxSources: field['boxSources']
          .array((item) => item.enumeration(VisionBoxSource.values)),
      tracking: field['tracking'].boolean(),
    );

VisionError _error(_Field field) => VisionError(
      field['code'].string(),
      retryable: field['retryable'].optional((item) => item.boolean()),
      detail: field['detail'].optional((item) => item.string()),
    );

VisionGeometryEvent _geometry(_Field root, VisionEventHeader header) {
  final analysisSize = _size(root['analysisSizePx']);
  final previewSize = _size(root['previewSizePx']);
  final analysisCrop = _rect(root['analysisCropPx'], (item) => item.integer());
  final contentRect =
      _rect(root['contentRectPx'], (item) => item.number(min: 0));
  if (analysisCrop.right > analysisSize.width ||
      analysisCrop.bottom > analysisSize.height) {
    root['analysisCropPx'].invalid(VisionParseIssue.range);
  }
  if (contentRect.right > previewSize.width ||
      contentRect.bottom > previewSize.height) {
    root['contentRectPx'].invalid(VisionParseIssue.range);
  }
  final rotation = root['rotationDegrees'].integer();
  if (!const [0, 90, 180, 270].contains(rotation)) {
    root['rotationDegrees'].invalid(VisionParseIssue.range);
  }
  final matrix = root['toPreviewPx'].array((item) => item.number(), length: 9);
  if (matrix[6] == 0 && matrix[7] == 0 && matrix[8] == 0) {
    root['toPreviewPx'].invalid(VisionParseIssue.inconsistent);
  }
  return VisionGeometryEvent(
    header,
    geometryId: root['geometryId'].integer(),
    lens: root['lens'].enumeration(VisionLens.values),
    aspectRatio: root['aspectRatio'].choice(const {
      '4:3': VisionAspectRatio.fourThree,
      '1:1': VisionAspectRatio.square,
      '16:9': VisionAspectRatio.sixteenNine,
    }),
    analysisSizePx: analysisSize,
    analysisCropPx: analysisCrop,
    rotationDegrees: rotation,
    space: root['space'].choice(const {
      'upright_crop_normalized': VisionCoordinateSpace.uprightCropNormalized,
    }),
    previewMirrored: root['previewMirrored'].boolean(),
    previewSizePx: previewSize,
    contentRectPx: contentRect,
    toPreviewPx: matrix,
  );
}

VisionResultEvent _result(
    _Field root, VisionEventHeader header, bool includeDebugPoints) {
  final status = root['status'].enumeration(VisionResultStatus.values);
  final hasResult =
      status == VisionResultStatus.ok || status == VisionResultStatus.partial;
  final subjects = root['subjects'];
  if (!hasResult && subjects.value != null) {
    subjects.invalid(VisionParseIssue.inconsistent);
  }
  final people = hasResult
      ? _unique(subjects, _subject, 'subjectId', (item) => item.subjectId)
      : null;
  if (status == VisionResultStatus.partial &&
      !people!.any((person) =>
          person.keypoints.any((point) => point.valid) ||
          person.boxSource == VisionBoxSource.detector)) {
    subjects.invalid(VisionParseIssue.inconsistent);
  }
  final received = root['frameReceivedAtMs'].integer();
  final completed = root['completedAtMs'].integer();
  final captured = root['capturedAtMs'].optional((item) => item.integer());
  if (completed < received || completed > header.emittedAtMs) {
    root['completedAtMs'].invalid(VisionParseIssue.inconsistent);
  }
  if (captured != null && captured > received) {
    root['capturedAtMs'].invalid(VisionParseIssue.inconsistent);
  }
  final inference = root['inferenceMs'];
  final rawPerformance = root['performance'].value;
  const timingKeys = [
    'preprocessMs',
    'pendingWaitMs',
    'ageAtInferenceStartMs',
    'callbackDispatchMs',
    'pendingReplacedCount',
    'busyBeforePreprocessCount',
    'preprocessStartedCount',
    'droppedBeforeInferenceCount',
    'droppedStaleGeometryCount',
  ];
  final performance = <String, int>{};
  if (rawPerformance is Map) {
    for (final key in timingKeys) {
      final value = rawPerformance[key];
      if (value is int && value >= 0) performance[key] = value;
    }
  }
  final error = root['error'];
  return VisionResultEvent(
    header,
    geometryId: root['geometryId'].integer(),
    frameId: root['frameId'].integer(),
    frameReceivedAtMs: received,
    completedAtMs: completed,
    capturedAtMs: captured,
    status: status,
    subjects: people,
    inferenceMs: hasResult
        ? inference.number(min: 0)
        : inference.optional((item) => item.number(min: 0)),
    error: status == VisionResultStatus.inferenceFailed
        ? _error(error)
        : error.optional(_error),
    performance: Map.unmodifiable(performance),
    debugPoints: hasResult && includeDebugPoints
        ? _debugPoints(root['debug'].value)
        : null,
  );
}

VisionDebugPoints? _debugPoints(Object? raw) {
  if (raw == null) return null;
  if (raw is! Map || raw['points'] is! List) {
    return VisionDebugPoints(
        const [], const [VisionDebugIssue.malformedPayload]);
  }
  final items = raw['points'] as List;
  if (items.length > VisionDebugPoints.names.length) {
    return VisionDebugPoints(const [], const [VisionDebugIssue.tooManyPoints]);
  }
  final points = <String, VisionDebugPoint>{};
  final seen = <String>{};
  final issues = <VisionDebugIssue>{};
  for (final item in items) {
    if (item is! Map) {
      issues.add(VisionDebugIssue.invalidPoint);
      continue;
    }
    final name = item['name'];
    if (name is! String || !VisionDebugPoints.names.contains(name)) {
      issues.add(VisionDebugIssue.unknownName);
      continue;
    }
    if (!seen.add(name)) {
      // Neither copy can be trusted as the actual anatomical point.
      points.remove(name);
      issues.add(VisionDebugIssue.duplicateName);
      continue;
    }
    final valid = item['valid'];
    final state = VisionDebugPointState.values
        .where((state) => state.name == item['pointState'])
        .firstOrNull;
    if (valid is! bool ||
        state == null ||
        valid != (state == VisionDebugPointState.valid)) {
      issues.add(VisionDebugIssue.invalidPoint);
      continue;
    }
    if (!item.containsKey('x') ||
        !item.containsKey('y') ||
        !item.containsKey('inFrameLikelihood')) {
      issues.add(VisionDebugIssue.missingFields);
    }
    final x = _finiteDebugNumber(item['x']);
    final y = _finiteDebugNumber(item['y']);
    final hasPosition = state == VisionDebugPointState.valid ||
        state == VisionDebugPointState.belowThreshold;
    VisionPoint? position;
    if (hasPosition && x != null && y != null) {
      position = VisionPoint(x, y);
    } else if (hasPosition || item['x'] != null || item['y'] != null) {
      issues.add(VisionDebugIssue.invalidCoordinates);
    }
    final probability = _finiteDebugNumber(item['inFrameLikelihood']);
    final keepProbability = probability != null &&
        probability >= 0 &&
        probability <= 1 &&
        state != VisionDebugPointState.missing;
    if (item['inFrameLikelihood'] != null && !keepProbability) {
      issues.add(VisionDebugIssue.invalidLikelihood);
    }
    points[name] = VisionDebugPoint(name, valid, state,
        position: position,
        inFrameLikelihood: keepProbability ? probability : null);
  }
  if (points.length != VisionDebugPoints.names.length) {
    issues.add(VisionDebugIssue.missingPoints);
  }
  return VisionDebugPoints(points.values, issues);
}

double? _finiteDebugNumber(Object? value) {
  final number = value is num ? value.toDouble() : null;
  return number != null && number.isFinite ? number : null;
}

VisionSubject _subject(_Field field) {
  final box =
      field['box'].optional((item) => _rect(item, (edge) => edge.number()));
  final source = field['boxSource']
      .optional((item) => item.enumeration(VisionBoxSource.values));
  if ((box == null) != (source == null)) {
    field[box == null ? 'box' : 'boxSource']
        .invalid(VisionParseIssue.inconsistent);
  }
  return VisionSubject(
    subjectId: field['subjectId'].string(),
    trackingId: field['trackingId'].optional((item) => item.string()),
    box: box,
    boxSource: source,
    detectionConfidence: field['detectionConfidence'].optional(_probability),
    keypoints:
        _unique(field['keypoints'], _keypoint, 'name', (item) => item.name),
    occlusion: field['occlusion']
        .optional((item) => item.enumeration(VisionOcclusion.values)),
    qualityFlags: field['qualityFlags']
        .optional((item) => item.array((flag) => flag.string())),
  );
}

VisionKeypoint _keypoint(_Field field) {
  final valid = field['valid'].boolean();
  final x = field['x'];
  final y = field['y'];
  if (!valid && (x.value != null || y.value != null)) {
    field.invalid(VisionParseIssue.inconsistent);
  }
  return VisionKeypoint(
    name: field['name'].string(),
    valid: valid,
    position: valid ? VisionPoint(x.number(), y.number()) : null,
    confidence: field['confidence'].optional(_probability),
    visibility: field['visibility'].optional(_probability),
  );
}

double _probability(_Field item) => item.number(min: 0, max: 1);

VisionPixelSize _size(_Field field) {
  final pair = field.array((item) => item.integer(min: 1), length: 2);
  return VisionPixelSize(pair[0], pair[1]);
}

VisionRect<T> _rect<T extends num>(_Field field, T Function(_Field) read) {
  final edges = field.array(read, length: 4);
  if (edges[0] >= edges[2] || edges[1] >= edges[3]) {
    field.invalid(VisionParseIssue.range);
  }
  return VisionRect(edges[0], edges[1], edges[2], edges[3]);
}

List<T> _unique<T>(_Field field, T Function(_Field) read, String key,
    String Function(T) identity) {
  final seen = <String>{};
  return field.array((item) {
    final value = read(item);
    if (!seen.add(identity(value)))
      item[key].invalid(VisionParseIssue.duplicate);
    return value;
  });
}

final class _InvalidField implements Exception {
  const _InvalidField(this.path, this.issue);

  final String path;
  final VisionParseIssue issue;
}

final class _Field {
  const _Field(this.value, this.path);

  final Object? value;
  final String path;

  _Field operator [](String key) =>
      _Field(_required<Map<Object?, Object?>>()[key], '$path.$key');

  Never invalid(VisionParseIssue issue) => throw _InvalidField(path, issue);

  T _required<T extends Object>() {
    final candidate = value;
    if (candidate is T) return candidate;
    invalid(
        candidate == null ? VisionParseIssue.required : VisionParseIssue.type);
  }

  T? optional<T>(T Function(_Field) read) => value == null ? null : read(this);

  String string() {
    final text = _required<String>();
    if (text.trim().isEmpty) invalid(VisionParseIssue.range);
    return text;
  }

  bool boolean() => _required<bool>();

  int integer({int min = 0}) {
    final count = _required<int>();
    if (count < min) invalid(VisionParseIssue.range);
    return count;
  }

  double number({num? min, num? max}) {
    final number = _required<num>().toDouble();
    if (!number.isFinite ||
        (min != null && number < min) ||
        (max != null && number > max)) invalid(VisionParseIssue.range);
    return number;
  }

  T choice<T extends Object>(Map<String, T> choices) {
    final choice = choices[string()];
    if (choice == null) invalid(VisionParseIssue.range);
    return choice;
  }

  T enumeration<T extends Enum>(List<T> values) {
    final name = string();
    for (final entry in values) {
      if (entry.name == name) return entry;
    }
    invalid(VisionParseIssue.range);
  }

  List<T> array<T>(T Function(_Field) read, {int? length}) {
    final items = _required<List<Object?>>();
    if (length != null && items.length != length)
      invalid(VisionParseIssue.range);
    return [
      for (var i = 0; i < items.length; i++)
        read(_Field(items[i], '$path[$i]')),
    ];
  }
}
