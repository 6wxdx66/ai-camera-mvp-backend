import 'dart:io';
import 'dart:async';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_app/works/work_store.dart';
import 'package:photo_app/works/work_review_page.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('a native recipe mismatch cannot save a misleading work', () async {
    final root = await Directory('D:/DevTemp').createTemp('w031-r2-mismatch-');
    final store = WorkStore(() async => root);
    await expectLater(
        store.capture(
            'r2-fixed',
            () async => {
                  'requestId': 'r2-fixed',
                  'path': File('test/fixtures/capture.jpg').absolute.path,
                  'filterRecipe': {
                    'id': 'original',
                    'strength': 0.0,
                    'version': 1
                  },
                  'captureContext': {
                    'filterRecipe': {'id': 'ccd', 'strength': .82, 'version': 1}
                  },
                }),
        throwsStateError);
    expect(await store.load(), isEmpty);
    await root.delete(recursive: true);
  });
  test('native session/config mismatch cannot add a work', () async {
    final root = await Directory('D:/DevTemp').createTemp('r1-mismatch-');
    final store = WorkStore(() async => root);
    await expectLater(
        store.capture(
            'r1-fixed',
            () async => {
                  'requestId': 'r1-fixed',
                  'path': File('test/fixtures/capture.jpg').absolute.path,
                  'sessionId': 'new-session',
                  'captureContext': {'sessionId': 'old-session'},
                }),
        throwsStateError);
    expect(await store.load(), isEmpty);
    await root.delete(recursive: true);
  });
  test('two JPEG records retain their own native metadata after reload',
      () async {
    final root = await Directory('D:/DevTemp').createTemp('w023-metadata-');
    final store = WorkStore(() async => root);
    final path = File('test/fixtures/capture.jpg').absolute.path;
    final rendered = await File(path).copy('${root.path}/fixture-render.jpg');
    for (final id in ['first', 'second']) {
      await store.capture(
          id,
          () async => {
                'requestId': id,
                'path': path,
                'aspectRatio': id == 'first' ? '4:3' : '1:1',
                if (id == 'first') 'score': 96,
                'originalPath': path,
                'renderedPath': id == 'first' ? rendered.path : null,
                if (id == 'first') 'renderStatus': 'ready',
                'recipeId': id == 'first' ? 'film' : 'ccd',
                'recipeVersion': 1,
                'strength': id == 'first' ? .65 : .60,
                'filterRecipe': {
                  'id': id == 'first' ? 'film' : 'ccd',
                  'version': 1
                },
                'filterAppliedToPreview': true,
                'filterAppliedToCapture': false,
                'cropSpace': 'normalized_capture',
                'jpegToViewMatrix': [1, 0, 0, 0, 1, 0, 0, 0, 1]
              });
    }
    final records = await WorkStore(() async => root).load();
    expect(records, hasLength(2));
    for (final record in records) {
      expect(record.metadata!['requestId'], record.requestId);
      expect(
          record.metadata!['score'], record.requestId == 'first' ? 96 : null);
      expect(record.metadata!['aspectRatio'],
          record.requestId == 'first' ? '4:3' : '1:1');
      expect(record.metadata!['cropSpace'], 'normalized_capture');
      expect(record.metadata!['recipeId'],
          record.requestId == 'first' ? 'film' : 'ccd');
      expect(record.metadata!['strength'],
          record.requestId == 'first' ? .65 : .60);
      if (record.requestId == 'first') {
        expect(await File((await store.bestPhoto(record))!).readAsBytes(),
            await rendered.readAsBytes());
      } else {
        expect(record.metadata!['renderedPath'], isNull);
      }
      expect(record.metadata!['filterAppliedToCapture'], isFalse);
      expect(await File(record.path).exists(), isTrue);
    }
    await root.delete(recursive: true);
  });
  testWidgets('JPEG review decodes original', (tester) async {
    await tester.runAsync(() async {
      final decoded = Completer<void>();
      final stream = FileImage(File('test/fixtures/capture.jpg').absolute)
          .resolve(ImageConfiguration.empty);
      final listener = ImageStreamListener((_, __) {
        if (!decoded.isCompleted) decoded.complete();
      }, onError: (Object error, StackTrace? stack) {
        if (!decoded.isCompleted) decoded.completeError(error, stack);
      });
      stream.addListener(listener);
      await decoded.future.timeout(const Duration(seconds: 10));
      stream.removeListener(listener);
    });
    await tester.pumpWidget(MaterialApp(
        home: WorkReviewPage(
            work: SavedWork('fixed-request-001',
                File('test/fixtures/capture.jpg').absolute.path))));
    await tester.pump();
    expect(tester.widget<RawImage>(find.byType(RawImage)).image, isNotNull);
  });
  test('success, duplicate callbacks, restart and failure', () async {
    final root = await Directory('D:/DevTemp').createTemp('w013-');
    final source =
        await File('test/fixtures/capture.jpg').copy('${root.path}/input.jpg');
    final bytes = await source.readAsBytes();
    final store = WorkStore(() async => Directory('${root.path}/works'));
    Future<Map<String, dynamic>> success() async =>
        {'path': source.path, 'requestId': 'fixed-request-001'};
    final saved = await Future.wait([
      store.capture('fixed-request-001', success),
      store.capture('fixed-request-001', success),
    ]);
    expect(saved.first.path, saved.last.path);
    expect(await store.load(), hasLength(1));
    await source.delete();
    final restarted = WorkStore(() async => Directory('${root.path}/works'));
    final records = await restarted.load();
    expect(records, hasLength(1));
    expect(await File(records.single.path).readAsBytes(), bytes);
    await expectLater(
        restarted.capture('failed-request', () async {
          throw StateError('CAPTURE_FAILED');
        }),
        throwsStateError);
    await expectLater(
        restarted.capture('empty-result', () async => {}), throwsStateError);
    expect(await restarted.load(), hasLength(1));
    await expectLater(
        restarted.capture(
            'cancelled-request',
            () async => {
                  'cancelled': true,
                  'path': records.single.path,
                }),
        throwsStateError);
    await expectLater(
        restarted.capture(
            'wrong-request',
            () async => {
                  'requestId': 'different-request',
                  'path': records.single.path,
                }),
        throwsStateError);
    expect(await restarted.load(), hasLength(1));
    await root.delete(recursive: true);
  });
}
