import 'dart:io';
import 'dart:async';
import 'package:path/path.dart' as p;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_app/editor/edit_recipe.dart';
import 'package:photo_app/editor/editor_render_adapter.dart';
import 'package:photo_app/works/work_store.dart';
import 'package:photo_app/native/camera_bridge.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('gallery export failure retains latest saved JPEG and retry succeeds',
      () async {
    final root = await Directory('D:/DevTemp').createTemp('w042b-export-');
    try {
      final photo = await File('test/fixtures/capture.jpg')
          .copy('${root.path}/render.jpg');
      var attempts = 0;
      final store = WorkStore(() async => root, exportPhoto: (id, path) async {
        expect(p.normalize(path), p.normalize(photo.path));
        if (++attempts == 1) throw PlatformException(code: 'EXPORT_FAILED');
        return {'uri': 'content://media/retry'};
      });
      final work = await store.capture(
          'retry',
          () async => {
                'requestId': 'retry',
                'path': photo.path,
                'renderedPath': photo.path,
                'renderStatus': 'ready'
              });
      await expectLater(store.export(work), throwsA(isA<PlatformException>()));
      expect(await photo.exists(), isTrue);
      expect(await File(work.path).exists(), isTrue);
      final saved = await store.export(work);
      expect(saved.metadata!['exportStatus'], 'saved');
      expect(attempts, 2);
    } finally {
      await root.delete(recursive: true);
    }
  });
  const caps = {
    'supported': true,
    'version': 2,
    'cropSpace': 'normalized_oriented'
  };
  for (final v in [-1.0, 0.0, 1.0]) {
    test('normalized mapping $v', () {
      final a = EditorRenderAdapter(capabilities: caps)
          .formalRequest(EditRecipe(exposure: v, contrast: v, saturation: v));
      expect(a['exposureEv'], v * 2);
      expect(a['contrast'], v < 0 ? 0.5 : (v == 0 ? 1.0 : 2.0));
      expect(a['saturation'], 1 + v);
      expect(a['strength'], 0);
    });
  }
  test('legacy channel arguments stay legacy', () async {
    Map? sent;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('guangji/camera'),
            (c) async {
      sent = c.arguments as Map;
      return {};
    });
    await CameraBridge.renderPhoto('old.jpg', {'id': 'film', 'strength': .5});
    expect(sent!.containsKey('renderVersion'), isFalse);
  });
  for (final failure in [
    'none',
    'render',
    'mismatch',
    'original',
    'outside',
    'params'
  ]) {
    test('commit isolation, reload, draft and old image protection: $failure',
        () async {
      final temp = await Directory('D:/DevTemp').createTemp('w042b-');
      final works = Directory('${temp.path}/works');
      await works.create();
      final renders = Directory('${temp.path}/renders');
      await renders.create();
      final fixture = File('test/fixtures/capture.jpg');
      final old = await fixture.copy('${renders.path}/old.jpg');
      var calls = 0;
      final gate = Completer<void>();
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
          .setMockMethodCallHandler(const MethodChannel('guangji/camera'),
              (c) async {
        if (c.method == 'getRenderCapabilities') return caps;
        final r = Map<String, dynamic>.from(c.arguments as Map);
        calls++;
        await gate.future;
        if (failure == 'render') throw PlatformException(code: 'INVALID_CROP');
        final output =
            await fixture.copy('${renders.path}/${r['renderId']}.jpg');
        return {
          ...r,
          'success': true,
          'renderedPath': failure == 'original'
              ? r['inputPath']
              : failure == 'outside'
                  ? fixture.absolute.path
                  : output.path,
          if (failure == 'params') 'exposureEv': 999,
          'originalPath': r['inputPath'],
          'version': 1,
          'width': 20,
          'height': 30,
          'renderId': failure == 'mismatch' ? 'old' : r['renderId']
        };
      });
      final store = WorkStore(() async => works);
      final work = await store.capture(
          'a',
          () async => {
                'path': fixture.absolute.path,
                'requestId': 'a',
                'renderedPath': old.path,
                'renderStatus': 'ready',
                'filterRecipe': {'id': 'film', 'strength': .5, 'version': 1},
                'filterAppliedToCapture': false
              });
      final recipe = EditRecipe(
          filter: {'id': 'original', 'strength': 0.0, 'version': 1},
          exposure: .5);
      final first = store.commitEdit(work, recipe),
          second = store.commitEdit(work, recipe);
      gate.complete();
      if (failure == 'none') {
        final saved = await first;
        await second;
        expect(saved.metadata!['renderedPath'], isNot(old.path));
        expect(
            (await store.loadEditSession(saved)).committedRecipe!.exposure, .5);
        expect((await store.loadEditSession(saved)).draft, isNull);
      } else {
        await expectLater(first, throwsA(anything));
        await expectLater(second, throwsA(anything));
        expect((await store.load()).single.metadata!['renderedPath'],
            p.normalize(old.path));
        expect((await store.loadEditSession(work)).draft, isNotNull);
      }
      expect(calls, 1);
      expect((await store.load()).length, 1);
      expect(await old.exists(), isTrue);
      expect(await File(work.path).exists(), isTrue);
      await temp.delete(recursive: true);
    });
  }
}
