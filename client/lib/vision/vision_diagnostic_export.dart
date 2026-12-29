import 'dart:convert';

import 'package:flutter/services.dart';

enum VisionDocumentOutcome { saved, cancelled, busy, failed }

/// Debug panel owns one exporter and captures the snapshot synchronously before
/// launching the Android document picker, which can pause the camera.
class VisionDiagnosticExporter {
  VisionDiagnosticExporter({
    MethodChannel channel =
        const MethodChannel('guangji/debug_vision_document'),
    DateTime Function()? clock,
  })  : _channel = channel,
        _clock = clock ?? DateTime.now;

  final MethodChannel _channel;
  final DateTime Function() _clock;
  bool _saving = false;
  bool get saving => _saving;

  Future<VisionDocumentOutcome> save(Map<String, Object?> snapshot) async {
    if (_saving) return VisionDocumentOutcome.busy;
    _saving = true;
    try {
      final time = _clock().toUtc();
      final timeline = snapshot['timeline'];
      if (timeline is! Map ||
          timeline['events'] is! List ||
          timeline['summaryOnly'] == true) return VisionDocumentOutcome.failed;
      final payload = Map<String, Object?>.of(snapshot)
        ..remove('sessionId')
        ..['document'] = {
          'kind': 'completeRetainedTimeline',
          'createdAtUtc': time.toIso8601String(),
        };
      final build = (snapshot['buildStage']?.toString() ?? 'unknown')
          .replaceAll(RegExp(r'[^a-zA-Z0-9_.-]'), '_');
      final stage = build.length > 45 ? build.substring(0, 45) : build;
      final round = timeline['round'] is int ? timeline['round'] : 0;
      final fileName =
          'vision-$stage-r$round-${time.microsecondsSinceEpoch}.json';
      final bytes = Uint8List.fromList(utf8.encode(jsonEncode(payload)));
      final result = await _channel.invokeMethod<String>('saveJson', {
        'fileName': fileName,
        'bytes': bytes,
      });
      return switch (result) {
        'saved' => VisionDocumentOutcome.saved,
        'cancelled' => VisionDocumentOutcome.cancelled,
        _ => VisionDocumentOutcome.failed,
      };
    } catch (_) {
      return VisionDocumentOutcome.failed;
    } finally {
      _saving = false;
    }
  }
}
