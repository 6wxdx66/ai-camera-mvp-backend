import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;
import 'dart:typed_data';
import 'dart:ui';

import 'package:path_provider/path_provider.dart';

import 'vision_coordinate_mapper.dart';
import 'vision_event.dart';
import 'vision_event_parser.dart';

const calibrationMarkers = ['A', 'B', 'C', 'D', 'E'];
const calibrationGroupIds = [
  'G01',
  'G02',
  'G03',
  'G04',
  'G05',
  'G06',
  'G07',
  'G08',
  'G09',
  'G10',
  'G11',
  'G12',
];

String calibrationGroup(
        VisionLens lens, VisionAspectRatio ratio, bool landscape) =>
    calibrationGroupIds[
        (lens == VisionLens.back ? 0 : 6) + (landscape ? 3 : 0) + ratio.index];

class VisionCalibrationPair {
  VisionCalibrationPair(Map<String, dynamic> payload)
      : id = payload['id'] as String,
        analysisImage = payload['analysisImage'] as Uint8List,
        previewImage = payload['previewImage'] as Uint8List,
        wireGeometry = Map<String, Object?>.from(payload['geometry'] as Map),
        inputSize = List<int>.from(payload['modelInputSizePx'] as List),
        frameId = payload['frameId'] as int,
        zoom = (payload['zoom'] as num).toDouble(),
        displayRotation = payload['displayRotationDegrees'] as int,
        receivedAt = payload['analysisReceivedAtMs'] as int,
        previewReadAt = payload['previewReadAtMs'] as int {
    final parsed = parseVisionEvent(wireGeometry);
    if (parsed is! VisionParsed ||
        parsed.event is! VisionGeometryEvent ||
        id.isEmpty ||
        inputSize.length != 2 ||
        inputSize.any((v) => v <= 0) ||
        frameId < 1 ||
        !zoom.isFinite ||
        (zoom - 1).abs() >= .001 ||
        !const [0, 90, 180, 270].contains(displayRotation) ||
        previewReadAt - receivedAt < 0 ||
        previewReadAt - receivedAt > 250 ||
        analysisImage.isEmpty ||
        previewImage.isEmpty) {
      throw const FormatException('Invalid calibration pair');
    }
    geometry = parsed.event as VisionGeometryEvent;
    final crop = geometry.analysisCropPx;
    final rotated = geometry.rotationDegrees % 180 != 0;
    if (inputSize[0] !=
            (rotated ? crop.bottom - crop.top : crop.right - crop.left) ||
        inputSize[1] !=
            (rotated ? crop.right - crop.left : crop.bottom - crop.top)) {
      throw const FormatException('Unexpected upright input dimensions');
    }
  }

  final String id;
  final Uint8List analysisImage, previewImage;
  final Map<String, Object?> wireGeometry;
  final List<int> inputSize;
  final int frameId, displayRotation, receivedAt, previewReadAt;
  final double zoom;
  late final VisionGeometryEvent geometry;

  bool matches(VisionGeometryEvent? current) =>
      current?.header.sessionId == geometry.header.sessionId &&
      current?.geometryId == geometry.geometryId;
}

Map<String, Object?> evaluateVisionCalibration({
  required VisionCalibrationPair pair,
  required VisionGeometryEvent? current,
  required Size logicalSize,
  required double dpr,
  required bool landscape,
  required Map<String, Offset> analysis,
  required Map<String, Offset> preview,
  required bool stationary,
}) {
  final g = pair.geometry;
  final group = calibrationGroup(g.lens, g.aspectRatio, landscape);
  final record = <String, Object?>{
    'id': pair.id,
    'group': group,
    'orientation': landscape ? 'landscape' : 'portrait',
    'geometry': pair.wireGeometry,
    'zoom': pair.zoom,
    'displayRotationDegrees': pair.displayRotation,
    'frameId': pair.frameId,
    'modelInputSizePx': pair.inputSize,
    'analysisReceivedAtMs': pair.receivedAt,
    'previewReadAtMs': pair.previewReadAt,
    'flutterPreviewLogicalSize': [logicalSize.width, logicalSize.height],
    'dpr': dpr,
    'stationaryConfirmed': stationary,
  };
  Map<String, Object?> invalid(String reason, {int count = 0}) => {
        ...record,
        'status': 'retest',
        'reason': reason,
        'validPointCount': count,
      };
  if (!pair.matches(current)) return invalid('session_or_geometry_changed');
  if (!stationary) return invalid('uncertain_motion_or_marker_quality');
  if ((logicalSize.width > logicalSize.height &&
          !landscape &&
          g.aspectRatio != VisionAspectRatio.square) ||
      (logicalSize.height > logicalSize.width &&
          landscape &&
          g.aspectRatio != VisionAspectRatio.square)) {
    return invalid('layout_orientation_mismatch');
  }
  final mapper = VisionCoordinateMapper.create(g, logicalSize, dpr);
  if (mapper == null) return invalid('invalid_matrix_or_preview_size');
  final rows = <Map<String, Object?>>[];
  final predicted = <String, Offset>{};
  final reference = <String, Offset>{};
  final shortSide = mapper.visible.shortestSide;
  for (final name in calibrationMarkers) {
    final a = analysis[name], b = preview[name];
    if (!_unitPoint(a) || !_unitPoint(b)) continue;
    final p = mapper.point(a!.dx, a.dy);
    final q = Offset(b!.dx * logicalSize.width, b.dy * logicalSize.height);
    if (p == null || !mapper.visible.contains(q)) continue;
    if (reference.values
            .any((other) => (other - q).distance < .015 * shortSide) ||
        rows.any((row) {
          final old = row['analysisNormalized'] as List<double>;
          return (Offset(old[0], old[1]) - a).distance < .015;
        })) return invalid('duplicate_marker_position', count: rows.length);
    predicted[name] = p;
    reference[name] = q;
    final delta = p - q;
    rows.add({
      'marker': name,
      'analysisNormalized': [a.dx, a.dy],
      'analysisPx': [a.dx * pair.inputSize[0], a.dy * pair.inputSize[1]],
      'previewNormalized': [b.dx, b.dy],
      'previewPx': [
        b.dx * g.previewSizePx.width,
        b.dy * g.previewSizePx.height
      ],
      'predicted': [p.dx, p.dy],
      'reference': [q.dx, q.dy],
      'dx': delta.dx,
      'dy': delta.dy,
      'distance': delta.distance,
      'normalizedError': delta.distance / shortSide,
    });
  }
  if (rows.length != calibrationMarkers.length)
    return invalid('missing_or_outside_reference', count: rows.length);

  double mean(String field) =>
      rows.fold<double>(0, (sum, row) => sum + (row[field] as double)) /
      rows.length;
  final maximum =
      rows.map((row) => row['normalizedError'] as double).reduce(math.max);
  final predictedRight = predicted['B']! - predicted['A']!;
  final referenceRight = reference['B']! - reference['A']!;
  double handedness(Map<String, Offset> points) {
    final x = points['B']! - points['A']!, y = points['D']! - points['A']!;
    return x.dx * y.dy - x.dy * y.dx;
  }

  final predictedHandedness = handedness(predicted),
      referenceHandedness = handedness(reference);
  if (referenceHandedness.abs() < shortSide * shortSide * .005) {
    return invalid('degenerate_reference', count: rows.length);
  }
  final mirrored = predictedHandedness.sign != referenceHandedness.sign;
  final angle = math.atan2(
          predictedRight.dx * referenceRight.dy -
              predictedRight.dy * referenceRight.dx,
          predictedRight.dx * referenceRight.dx +
              predictedRight.dy * referenceRight.dy) *
      180 /
      math.pi;
  final rotation = !mirrored && angle.abs() >= 45;
  final pass = maximum <= .03 + 1e-12 && !mirrored && !rotation;
  return {
    ...record,
    'status': pass ? 'within_threshold' : 'over_threshold',
    'reason': pass
        ? null
        : mirrored
            ? 'suspected_mirror'
            : rotation
                ? 'suspected_rotation'
                : 'error_over_3_percent',
    'space': 'preview_local_logical_px',
    'effectivePreviewRect': [
      mapper.visible.left,
      mapper.visible.top,
      mapper.visible.right,
      mapper.visible.bottom
    ],
    'effectiveShortSide': shortSide,
    'points': rows,
    'validPointCount': rows.length,
    'meanError': mean('normalizedError'),
    'maxError': maximum,
    'worstMarker':
        rows.firstWhere((row) => row['normalizedError'] == maximum)['marker'],
    'meanDx': mean('dx'),
    'meanDy': mean('dy'),
    'suspectedMirror': mirrored,
    'suspectedRotation': rotation,
    'axisAngleDegrees': angle,
  };
}

bool _unitPoint(Offset? p) =>
    p != null && p.isFinite && p.dx >= 0 && p.dx < 1 && p.dy >= 0 && p.dy < 1;

class VisionCalibrationStore {
  VisionCalibrationStore(this.directory);

  static Future<VisionCalibrationStore> open() async {
    final root = await getApplicationSupportDirectory();
    return VisionCalibrationStore(
        Directory('${root.path}/debug_vision_calibration'));
  }

  final Directory directory;
  File _file(String group) => File('${directory.path}/$group.json');
  Directory get _history => Directory('${directory.path}/history');

  Future<Map<String, Map<String, Object?>>> load() async {
    final records = <String, Map<String, Object?>>{};
    final ids = <String>{};
    for (final group in calibrationGroupIds) {
      final file = _file(group);
      if (!await file.exists()) continue;
      try {
        final value = jsonDecode(await file.readAsString());
        if (value is Map<String, Object?> &&
            value['group'] == group &&
            value['id'] is String &&
            ids.add(value['id'] as String)) {
          records[group] = value;
        }
      } on FormatException {
        // Interrupted or malformed reports are left uncounted.
      }
    }
    return records;
  }

  Future<void> save(Map<String, Object?> record) async {
    final group = record['group'];
    final id = record['id'];
    if (group is! String ||
        !calibrationGroupIds.contains(group) ||
        id is! String ||
        id.isEmpty) {
      throw ArgumentError('Invalid calibration record');
    }
    final current = await load();
    if (current.values.any((old) => old['id'] == id) ||
        await _archiveFile(id).exists()) {
      throw StateError('Duplicate calibration ID');
    }
    await directory.create(recursive: true);
    final previous = current[group];
    if (previous != null) {
      await _history.create(recursive: true);
      final archive = _archiveFile(previous['id'] as String);
      if (!await archive.exists()) await _write(archive, previous);
    }
    await _write(_file(group), record);
  }

  File _archiveFile(String id) =>
      File('${_history.path}/${base64Url.encode(utf8.encode(id))}.json');

  Future<void> _write(File destination, Map<String, Object?> record) async {
    final temporary = File('${destination.path}.tmp');
    await temporary.writeAsString(jsonEncode(record), flush: true);
    await temporary.rename(destination.path);
  }

  Future<List<Map<String, Object?>>> loadHistory() async {
    if (!await _history.exists()) return const [];
    final entries = await _history.list(followLinks: false).toList();
    entries.sort((a, b) => a.path.compareTo(b.path));
    final history = <Map<String, Object?>>[];
    for (final entry in entries.whereType<File>()) {
      if (!entry.path.endsWith('.json')) continue;
      try {
        final value = jsonDecode(await entry.readAsString());
        if (value is Map<String, Object?> &&
            value['id'] is String &&
            calibrationGroupIds.contains(value['group'])) {
          history.add(value);
        }
      } on FormatException {
        // Leave damaged archive files in place.
      }
    }
    return history;
  }
}

Map<String, Object?> calibrationReport(
        Map<String, Map<String, Object?>> records,
        {String? group,
        List<Map<String, Object?>> history = const []}) =>
    {
      'protocolVersion': 1,
      'stage': 'W05.4-A-R1',
      'toolVersion': 2,
      'appVersion':
          const String.fromEnvironment('APP_VERSION', defaultValue: 'unknown'),
      'method': 'paired_static_frames_manual_centers',
      'referenceSource': 'actual_native_preview_bitmap_manual_taps',
      'targetMaxNormalizedError': .03,
      'groups': {
        for (final id in calibrationGroupIds)
          id: records[id]?['status'] ?? 'pending'
      },
      'records': records.entries
          .where((e) => group == null || e.key == group)
          .map((e) => e.value)
          .toList(),
      'previousRecords': history
          .where((e) => group == null || e['group'] == group)
          .where(
              (e) => !records.values.any((current) => current['id'] == e['id']))
          .toList(),
    };
