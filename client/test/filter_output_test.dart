import 'dart:async';
import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_app/camera/filter_controller.dart';
import 'package:photo_app/works/work_store.dart';

Map<String, dynamic> ack(Map<String, dynamic> r) => {
      ...r,
      'applied': true,
      'previewApplied': r['id'] != 'original',
      'applySequence': 1,
      'lastValid': cameraFilters.first.recipe
    };
final ready = cameraFilters
    .map((f) => FilterChoice(f.id, f.name, true, f.recipe))
    .toList();
void main() {
  test(
      'comparison uses native original but preserves formal recipe, restoring exact strength',
      () async {
    final calls = <Map<String, dynamic>>[];
    final c = FilterController(
        choices: ready,
        apply: (r) async {
          calls.add(Map.of(r));
          return ack(r);
        });
    c.select('film');
    c.setPercent(36.55);
    await c.flush();
    await c.beginComparison();
    expect(c.showingOriginal, isTrue);
    expect(c.selectedId, 'film');
    await expectLater(c.shutterRecipe(), throwsStateError);
    expect(calls.last['id'], 'original');
    await c.endComparison();
    expect(c.comparing, isFalse);
    expect(calls.last['strength'], closeTo(.3655, 1e-8));
    expect((await c.shutterRecipe())['id'], 'film');
    c.dispose();
  });
  test(
      'release before original ack and session cancellation cannot mark old compare active',
      () async {
    final gate = Completer<Map<String, dynamic>>();
    final c = FilterController(
        choices: ready,
        apply: (r) async => r['id'] == 'original' ? await gate.future : ack(r));
    c.select('ccd');
    await c.flush();
    final begin = c.beginComparison();
    await Future<void>.delayed(Duration.zero);
    c.cancelComparison();
    gate.complete(ack(Map.of(cameraFilters.first.recipe)));
    await begin;
    expect(c.showingOriginal, isFalse);
    expect(c.selectedId, 'ccd');
    await c.restore();
    expect(c.synchronized, isTrue);
    c.dispose();
  });
  test('comparison restore failure keeps shutter protected', () async {
    var fail = false;
    final c = FilterController(
        choices: ready,
        apply: (r) async {
          if (fail && r['id'] == 'film') throw StateError('GL failed');
          return ack(r);
        });
    c.select('film');
    await c.flush();
    await c.beginComparison();
    fail = true;
    await c.endComparison();
    expect(c.synchronized, isFalse);
    await expectLater(c.shutterRecipe(), throwsStateError);
    fail = false;
    await c.beginComparison();
    await c.endComparison();
    expect(c.error, isNull);
    expect((await c.shutterRecipe())['id'], 'film');
    c.dispose();
  });
  for (final fails in [false, true]) {
    test('render result isolation and original survival, fail=$fails',
        () async {
      final root = await Directory('D:/DevTemp').createTemp('w033-render-');
      try {
        final input = File('test/fixtures/capture.jpg').absolute;
        final out = await input.copy('${root.path}/output.jpg');
        var calls = 0;
        var reject = fails;
        final gate = Completer<void>();
        final store = WorkStore(() => Future.value(root),
            renderPhoto: (path, recipe, id) async {
          calls++;
          await gate.future;
          if (reject) throw StateError('render failed');
          return {
            'requestId': id,
            'path': out.path,
            'recipeId': recipe['id'],
            'version': 1,
            'strength': recipe['strength'],
            'renderApplied': true
          };
        });
        final recipe = {'id': 'ccd', 'version': 1, 'strength': .8214};
        final work = await store.capture(
            'frozen',
            () async => {
                  'path': input.path,
                  'requestId': 'frozen',
                  'filterRecipe': recipe,
                  'filterAppliedToCapture': false
                });
        final a = store.render(work);
        final b = store.render(work);
        // Changing external state after capture cannot change the stored recipe.
        recipe['id'] = 'film';
        gate.complete();
        if (fails) {
          await expectLater(a, throwsStateError);
          await expectLater(b, throwsStateError);
        } else {
          final r = await a;
          await b;
          expect(r.metadata!['renderRecipe']['id'], 'ccd');
          expect(r.metadata!['renderedPath'], isNot(r.path));
        }
        expect(calls, 1);
        expect(await File(work.path).exists(), isTrue);
        final reloaded = (await store.load()).single;
        expect(reloaded.metadata!['renderStatus'], fails ? 'failed' : 'ready');
        expect(reloaded.metadata!['filterAppliedToCapture'], isFalse);
        if (fails) {
          reject = false;
          final retried = await store.render(reloaded);
          expect(retried.metadata!['renderStatus'], 'ready');
          expect(calls, 2);
          expect(await File(work.path).exists(), isTrue);
        }
      } finally {
        await root.delete(recursive: true);
      }
    });
  }
  for (final (fails, gated) in [
    (false, false),
    (true, false),
    (false, true),
    (true, true),
  ]) {
    test(
        'export reports result and deduplicates taps, fail=$fails, gated=$gated',
        () async {
      final root = await Directory('D:/DevTemp').createTemp('w033-export-');
      addTearDown(() => root.delete(recursive: true));
      final input = File('test/fixtures/capture.jpg').absolute;
      final out = await input.copy('${root.path}/result.jpg');
      var calls = 0;
      final error = StateError('disk full');
      final started = Completer<void>();
      final release = Completer<void>();
      final store = WorkStore(() => Future.value(root),
          renderPhoto: (path, r, id) async => {
                'requestId': id,
                'path': out.path,
                'recipeId': r['id'],
                'version': 1,
                'strength': r['strength'],
                'renderApplied': true
              },
          exportPhoto: (id, path) async {
            calls++;
            if (gated) {
              if (!started.isCompleted) started.complete();
              await release.future;
            }
            if (fails) throw error;
            return {'uri': 'content://media/123'};
          });
      addTearDown(() async {
        if (!release.isCompleted) release.complete();
        await store.whenIdle();
      });
      final work = await store.capture(
          'export',
          () async => {
                'requestId': 'export',
                'path': input.path,
                'filterRecipe': {'id': 'film', 'version': 1, 'strength': .37}
              });
      final a = store.export(work);
      final b = store.export(work);
      // Both export wrappers can fail from the same shared batch before
      // either assertion finishes, so attach both listeners before awaiting.
      final both = fails
          ? Future.wait([
              expectLater(a, throwsA(same(error))),
              expectLater(b, throwsA(same(error))),
            ])
          : Future.wait([a, b]);
      await Future.wait([
        both,
        if (gated) started.future.then((_) => release.complete()),
      ], eagerError: true);
      expect(calls, 1);
      final saved = (await store.load()).single;
      expect(saved.metadata!['exportStatus'], fails ? 'failed' : 'saved');
      expect(await File(saved.path).exists(), isTrue);
    });
  }
}
