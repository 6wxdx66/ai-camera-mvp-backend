import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_app/camera/filter_controller.dart';
import 'package:photo_app/camera/capture_request.dart';
import 'package:photo_app/works/work_store.dart';

Map<String, dynamic> confirm(Map<String, dynamic> r) => {
      ...r,
      'applied': true,
      'previewApplied': r['id'] != 'original',
      'applySequence': 1,
      'lastValid': {'id': 'original', 'strength': 0.0, 'version': 1}
    };
final choices = cameraFilters
    .map((f) => FilterChoice(f.id, f.name, true, f.recipe))
    .toList();
void main() {
  for (final scenario in [
    [('film', 37.0), ('ccd', 82.0)],
    [('instant', 25.0)],
    [('film', 65.0), ('ccd', 60.0), ('instant', 70.0), ('film', 37.0)],
    [('original', 0.0)],
    [('film', 0.0)],
    [('ccd', 100.0)],
  ]) {
    test('immediate shutter uses latest intent $scenario', () async {
      final c =
          FilterController(choices: choices, apply: (r) async => confirm(r));
      for (final step in scenario) {
        c.select(step.$1);
        c.setPercent(step.$2);
      }
      final frozen =
          CaptureRequest.snapshot({'filterRecipe': await c.shutterRecipe()});
      expect((frozen['filterRecipe'] as Map)['id'], scenario.last.$1);
      expect(
          (frozen['filterRecipe'] as Map)['strength'], scenario.last.$2 / 100);
      c.select('original');
      await c.flush();
      expect((frozen['filterRecipe'] as Map)['id'], scenario.last.$1);
      expect(() => (frozen['filterRecipe'] as Map)['strength'] = .9,
          throwsUnsupportedError);
      c.dispose();
    });
  }
  for (final code in [
    'FILTER_APPLY_FAILED',
    'FILTER_TIMEOUT',
    'PIPELINE_NOT_READY'
  ]) {
    test('shutter refuses unconfirmed latest selection: $code', () async {
      final c = FilterController(
          choices: choices,
          apply: (r) async {
            throw PlatformException(code: code, details: {
              'preservedLastValid': true,
              'lastValid': {'id': 'original', 'strength': 0.0, 'version': 1}
            });
          });
      c.select('ccd');
      await expectLater(c.shutterRecipe(), throwsStateError);
      expect(c.selectedId, 'original');
      c.dispose();
    });
  }
  test('late superseded ack cannot overwrite final shutter choice', () async {
    final gate = Completer<Map<String, dynamic>>();
    final c = FilterController(
        choices: choices,
        apply: (r) async => r['id'] == 'ccd' ? await gate.future : confirm(r));
    c.select('ccd');
    await Future<void>.delayed(Duration.zero);
    c.select('film');
    c.setPercent(37);
    final shot = c.shutterRecipe();
    gate.complete(confirm({'id': 'ccd', 'strength': .82, 'version': 1}));
    expect((await shot)['id'], 'film');
    expect(c.percent, 37);
    c.dispose();
  });
  test(
      'CCD82 and film37 persist independently and duplicate callback is idempotent',
      () async {
    final root = await Directory('D:/DevTemp').createTemp('w032-');
    try {
      final store = WorkStore(() => Future.value(root));
      final ids = <String>{};
      for (final r in [('ccd', .82), ('film', .37)]) {
        final id = CaptureRequest.newId();
        ids.add(id);
        final recipe = {'id': r.$1, 'strength': r.$2, 'version': 1};
        final payload = {
          'requestId': id,
          'path': File('test/fixtures/capture.jpg').absolute.path,
          'filterRecipe': recipe,
          'captureContext': CaptureRequest.snapshot({'filterRecipe': recipe}),
          'filterAppliedToCapture': false
        };
        await store.capture(id, () async => payload);
        await store.capture(id, () async => payload);
      }
      final restored = await WorkStore(() => Future.value(root)).load();
      expect(ids, hasLength(2));
      expect(restored, hasLength(2));
      expect(
          restored
              .map((r) => (r.metadata!['filterRecipe'] as Map)['strength'])
              .toSet(),
          {.82, .37});
    } finally {
      await root.delete(recursive: true);
    }
  });
}
