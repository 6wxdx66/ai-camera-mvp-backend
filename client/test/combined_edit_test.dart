import 'dart:io';
import 'dart:async';
import 'package:path/path.dart' as p;
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_app/editor/edit_recipe.dart';
import 'package:photo_app/editor/editor_render_adapter.dart';
import 'package:photo_app/works/work_store.dart';
import 'package:photo_app/works/work_export.dart';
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
  test('late capture render cannot replace a committed edit for the same work',
      () async {
    final temp =
        await Directory('D:/DevTemp').createTemp('w043b-render-order-');
    final works = await Directory(p.join(temp.path, 'works')).create();
    final renders = await Directory(p.join(temp.path, 'renders')).create();
    final fixture = File('test/fixtures/capture.jpg').absolute;
    final editStarted = Completer<void>();
    final captureStarted = Completer<void>();
    final finishEdit = Completer<void>();
    final finishCapture = Completer<void>();
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const channel = MethodChannel('guangji/camera');
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getRenderCapabilities') return caps;
      final args = Map<String, dynamic>.from(call.arguments as Map);
      editStarted.complete();
      await finishEdit.future;
      final output = await fixture.copy(p.join(renders.path, 'edited-ccd.jpg'));
      return {
        ...args,
        'success': true,
        'originalPath': args['inputPath'],
        'renderedPath': output.path,
        'version': 1,
        'width': 20,
        'height': 30,
      };
    });
    try {
      final store =
          WorkStore(() async => works, renderPhoto: (_, __, id) async {
        captureStarted.complete();
        await finishCapture.future;
        final output =
            await fixture.copy(p.join(renders.path, 'capture-film.jpg'));
        return {
          'requestId': id,
          'path': output.path,
          'recipeId': 'film',
          'version': 1,
          'strength': .37,
          'renderApplied': true,
        };
      });
      final work = await store.capture(
          'render-order',
          () async => {
                'requestId': 'render-order',
                'path': fixture.path,
                'filterRecipe': {'id': 'film', 'version': 1, 'strength': .37},
              });
      final edit = store.commitEdit(work,
          EditRecipe(filter: {'id': 'ccd', 'version': 1, 'strength': .82}));
      await editStarted.future.timeout(const Duration(seconds: 5));
      final capture = store.render(work);
      await captureStarted.future.timeout(const Duration(seconds: 5));
      finishEdit.complete();
      final committed = await edit;
      final currentOutput = committed.metadata!['renderedPath'] as String;
      final exportStore =
          WorkStore(() async => works, exportPhoto: (id, input) async {
        expect(input, currentOutput);
        return {'uri': 'content://media/edited-ccd'};
      });
      final exported = await exportStore.exportSelection(
          committed, WorkExportChoice.rendered);
      expect(exported.results.single.error, isNull);
      finishCapture.complete();
      await capture;
      final restoredStore = WorkStore(() async => works);
      final restored = (await restoredStore.load()).single;
      expect(
          (await restoredStore.loadEditSession(restored))
              .committedRecipe!
              .filter['id'],
          'ccd');
      expect(restored.metadata!['renderedPath'],
          committed.metadata!['renderedPath'],
          reason:
              'The capture-time film output must not become the CCD edit output');
      expect(restored.metadata!['editRenderReceipt']['filterId'], 'ccd');
      expect(restored.metadata!['renderRecipe']['id'], 'ccd');
      expect(restored.metadata!['renderStatus'], 'ready');
      expect(restored.metadata!['exportStatus'], 'saved');
      expect(restored.metadata!['exportUri'], 'content://media/edited-ccd');
      expect(await File(currentOutput).exists(), isTrue);
      expect(await File(work.path).readAsBytes(), await fixture.readAsBytes());
      expect(await File(p.join(renders.path, 'capture-film.jpg')).exists(),
          isTrue);
    } finally {
      messenger.setMockMethodCallHandler(channel, null);
      await temp.delete(recursive: true);
    }
  });
  group('coordinated render writeback', () {
    late Directory temp, works, renders;
    late File fixture;
    late WorkStore store;
    const camera = MethodChannel('guangji/camera');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const ccd = {'id': 'ccd', 'version': 1, 'strength': .82};
    const film = {'id': 'film', 'version': 1, 'strength': .37};

    Future<SavedWork> capture(String id) => store.capture(
        id,
        () async => {
              'requestId': id,
              'path': fixture.path,
              'filterRecipe': film,
            });
    Future<Map<String, dynamic>> legacyReceipt(String id) async {
      final output = await fixture.copy(p.join(renders.path, '$id-film.jpg'));
      return {
        'requestId': id,
        'path': output.path,
        'recipeId': 'film',
        'version': 1,
        'strength': .37,
        'renderApplied': true
      };
    }

    void combined({Future<void> Function(Map<String, dynamic>)? before}) {
      messenger.setMockMethodCallHandler(camera, (call) async {
        if (call.method == 'getRenderCapabilities') return caps;
        final args = Map<String, dynamic>.from(call.arguments as Map);
        await before?.call(args);
        final output =
            await fixture.copy(p.join(renders.path, '${args['renderId']}.jpg'));
        return {
          ...args,
          'success': true,
          'originalPath': args['inputPath'],
          'renderedPath': output.path,
          'version': 1,
          'width': 20,
          'height': 30
        };
      });
    }

    Future<void> draft(
        SavedWork work, EditRecipe recipe, WorkStore writer) async {
      final session = await writer.loadEditSession(work);
      await writer.saveEditDraft(
          work,
          EditDraft(
              workId: work.requestId,
              requestId: work.requestId,
              originalReference: session.originalReference,
              recipe: recipe,
              updatedAt: DateTime.utc(2026),
              captureRecipe: session.captureRecipe));
    }

    setUp(() async {
      temp = await Directory('D:/DevTemp').createTemp('w043b-r1-');
      works = await Directory(p.join(temp.path, 'works')).create();
      renders = await Directory(p.join(temp.path, 'renders')).create();
      fixture = File('test/fixtures/capture.jpg').absolute;
    });
    tearDown(() async {
      messenger.setMockMethodCallHandler(camera, null);
      await temp.delete(recursive: true);
    });

    for (final mode in [
      'late success',
      'late failure',
      'in order',
      'draft only',
      'edit fails'
    ]) {
      test('capture rendering and editing: $mode', () async {
        final initialStarted = Completer<void>();
        final finishInitial = Completer<void>();
        store = WorkStore(() async => works, renderPhoto: (_, __, id) async {
          initialStarted.complete();
          await finishInitial.future;
          if (mode == 'late failure') throw StateError('capture LUT failed');
          return legacyReceipt(id);
        });
        combined(before: (_) async {
          if (mode == 'edit fails')
            throw PlatformException(code: 'RENDER_FAILED');
        });
        final work = await capture('photo');
        final initial = store.render(work);
        await initialStarted.future.timeout(const Duration(seconds: 5));
        final editor = WorkStore(() async => works);
        final recipe = EditRecipe(filter: ccd, exposure: .4);
        String? editedPath;
        if (mode == 'late failure' || mode == 'late success') {
          editedPath =
              (await editor.commitEdit(work, recipe)).metadata!['renderedPath'];
          // A subsequent draft belongs to the user, even as the old work finishes.
          await draft(work, recipe.copy(exposure: .7), editor);
        } else if (mode == 'draft only') {
          await draft(work, recipe, editor);
        } else if (mode == 'edit fails') {
          await expectLater(editor.commitEdit(work, recipe),
              throwsA(isA<PlatformException>()));
        }
        finishInitial.complete();
        final result = await initial;
        expect(result.metadata!['renderStatus'], 'ready');
        if (mode == 'in order') {
          expect(result.metadata!['renderRecipe']['id'], 'film');
          editedPath =
              (await editor.commitEdit(work, recipe)).metadata!['renderedPath'];
        }
        final reloaded = WorkStore(() async => works);
        final finalWork = (await reloaded.load()).single;
        final session = await reloaded.loadEditSession(finalWork);
        expect(finalWork.metadata!['renderStatus'], 'ready');
        expect(finalWork.metadata!['renderError'], isNull);
        expect(session.captureRecipe, film);
        if (editedPath != null) {
          expect(await reloaded.bestPhoto(finalWork), editedPath);
          expect(session.committedRecipe!.filter, ccd);
        } else {
          expect(p.normalize((await reloaded.bestPhoto(finalWork))!),
              p.normalize(p.join(renders.path, 'photo-film.jpg')));
          expect(session.committedRecipe, isNull);
        }
        expect(
            session.draft?.recipe.exposure,
            switch (mode) {
              'late failure' || 'late success' => .7,
              'in order' => null,
              _ => .4,
            });
      });
    }

    test(
        'different work can commit while first edit is open and a newer draft survives',
        () async {
      store = WorkStore(() async => works);
      final a = await capture('a'), b = await capture('b');
      final aStarted = Completer<void>();
      final finishA = Completer<void>();
      final calls = <String>[];
      combined(before: (args) async {
        final id = args['requestId'] as String;
        calls.add(id);
        if (id == 'a' && !aStarted.isCompleted) {
          aStarted.complete();
          await finishA.future;
        }
      });
      final secondStore = WorkStore(() async => works);
      final recipe = EditRecipe(filter: ccd);
      final first = store.commitEdit(a, recipe);
      await aStarted.future.timeout(const Duration(seconds: 5));
      final duplicate = secondStore.commitEdit(a, recipe);
      await expectLater(secondStore.commitEdit(a, EditRecipe(filter: film)),
          throwsStateError);
      final savedB = await secondStore
          .commitEdit(b, EditRecipe(filter: film))
          .timeout(const Duration(seconds: 5));
      await draft(a, recipe.copy(exposure: .8), secondStore);
      finishA.complete();
      final savedA = await first;
      expect((await duplicate).metadata!['renderedPath'],
          savedA.metadata!['renderedPath']);
      expect(calls, ['a', 'b']);
      expect(savedA.metadata!['renderedPath'],
          isNot(savedB.metadata!['renderedPath']));
      final restarted = WorkStore(() async => works);
      expect(
          (await restarted.loadEditSession(savedA)).draft!.recipe.exposure, .8);
      expect((await restarted.loadEditSession(savedB)).draft, isNull);
      expect((await restarted.loadEditSession(savedA)).committedRecipe!.filter,
          ccd);
      final retry = await secondStore.commitEdit(a, EditRecipe(filter: film));
      expect(retry.metadata!['renderRecipe']['id'], 'film');
    });

    test('obsolete thumbnail cannot attach to the new edited record', () async {
      final oldStarted = Completer<void>();
      final finishOld = Completer<void>();
      store = WorkStore(() async => works,
          thumbnailDirectory: () async => temp,
          createThumbnail: (path, _) async {
            if (p.normalize(p.dirname(path)) == p.normalize(works.path)) {
              oldStarted.complete();
              await finishOld.future;
              return (await fixture.copy(p.join(temp.path, 'old-thumb.jpg')))
                  .path;
            }
            return (await fixture.copy(p.join(temp.path, 'edited-thumb.jpg')))
                .path;
          });
      combined();
      final work = await capture('thumb');
      final old = store.thumbnail(work);
      await oldStarted.future.timeout(const Duration(seconds: 5));
      final saved = await store.commitEdit(work, EditRecipe(filter: ccd));
      final current = await store.thumbnail(saved);
      finishOld.complete();
      expect(await old, isNull);
      final reloaded = (await WorkStore(() async => works).load()).single;
      expect(p.basename(current!), 'edited-thumb.jpg');
      expect(reloaded.index['thumbnailRelativePath'], 'edited-thumb.jpg');
    });
  });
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
      if (failure == 'none') {
        gate.complete();
        final saved = await first;
        await second;
        expect(saved.metadata!['renderedPath'], isNot(old.path));
        expect(
            (await store.loadEditSession(saved)).committedRecipe!.exposure, .5);
        expect((await store.loadEditSession(saved)).draft, isNull);
      } else {
        // Both coalesced callers can fail on the same turn.
        final rejected = Future.wait([
          expectLater(first, throwsA(anything)),
          expectLater(second, throwsA(anything)),
        ]);
        gate.complete();
        await rejected;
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
