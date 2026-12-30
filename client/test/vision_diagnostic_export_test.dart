import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_app/vision/vision_diagnostic_export.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const channel = MethodChannel('guangji/debug_vision_document');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  tearDown(() => messenger.setMockMethodCallHandler(channel, null));

  test('exports an immutable UTF-8 snapshot over 50,000 characters', () async {
    final selected = Completer<void>();
    final directory =
        await Directory.systemTemp.createTemp('guangji-json-test');
    addTearDown(() => directory.delete(recursive: true));
    File? file;
    messenger.setMockMethodCallHandler(channel, (call) async {
      expect(call.method, 'saveJson');
      final args = call.arguments as Map;
      await selected.future;
      final name = args['fileName'] as String;
      expect(name, matches(r'^vision-W05\.5-B2-R1-r4-\d+\.json$'));
      file = File('${directory.path}/$name');
      await file!.writeAsBytes(args['bytes'] as Uint8List);
      return 'saved';
    });
    final event = {'label': '姿态确认', 'payload': List.filled(50010, 'a').join()};
    final timeline = <String, Object?>{
      'round': 4,
      'events': [event],
      'overwritten': 2,
      'hasOverwritten': true,
    };
    final snapshot = <String, Object?>{
      'buildStage': 'W05.5-B2-R1',
      'timeline': timeline,
      'sessionId': 'raw-session',
      'guidanceEvidence': <String, Object?>{
        'records': [
          {
            'id': 1,
            'frames': [
              {'frameId': 17}
            ]
          }
        ],
      },
    };
    final original = jsonDecode(jsonEncode(timeline));
    final exporter = VisionDiagnosticExporter(
        channel: channel, clock: () => DateTime.utc(2026, 1, 1));
    final ongoing = exporter.save(snapshot);
    expect(exporter.saving, true);
    event['label'] = 'subsequent pose';
    timeline['overwritten'] = 20;
    (snapshot['guidanceEvidence'] as Map)['records'] = [];
    expect(await exporter.save(snapshot), VisionDocumentOutcome.busy);
    selected.complete();
    expect(await ongoing, VisionDocumentOutcome.saved);
    final stored = await file!.readAsString();
    expect(stored.length, greaterThan(50000));
    final copy = jsonDecode(stored) as Map;
    expect(copy['timeline'], original);
    expect(
        copy['guidanceEvidence']['records'].single['frames'].single['frameId'],
        17);
    expect(copy['document']['kind'], 'completeRetainedTimeline');
    expect(copy.containsKey('sessionId'), false);
    expect(exporter.saving, false);
  });

  test('cancel, picker error, write error and retry are distinct', () async {
    final exporter = VisionDiagnosticExporter(channel: channel);
    final snapshot = <String, Object?>{
      'timeline': {'round': 1, 'events': []}
    };
    messenger.setMockMethodCallHandler(channel, (_) async => 'cancelled');
    expect(await exporter.save(snapshot), VisionDocumentOutcome.cancelled);
    for (final code in ['DOCUMENT_PICKER_FAILED', 'DOCUMENT_WRITE_FAILED']) {
      messenger.setMockMethodCallHandler(channel, (_) async {
        throw PlatformException(code: code);
      });
      expect(await exporter.save(snapshot), VisionDocumentOutcome.failed);
      expect(exporter.saving, false);
    }
    var nativeCalls = 0;
    messenger.setMockMethodCallHandler(channel, (_) async {
      nativeCalls++;
      return 'saved';
    });
    expect(
        await exporter.save({
          'timeline': {'summaryOnly': true, 'events': []}
        }),
        VisionDocumentOutcome.failed);
    expect(nativeCalls, 0);
    expect(await exporter.save(snapshot), VisionDocumentOutcome.saved);
    expect(nativeCalls, 1);
  });
}
