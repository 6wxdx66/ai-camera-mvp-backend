import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:path/path.dart' as p;
import 'package:photo_app/editor/edit_recipe.dart';
import 'package:photo_app/works/render_cleanup.dart';
import 'package:photo_app/works/work_export.dart';
import 'package:photo_app/works/work_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final fixture = File('test/fixtures/capture.jpg').absolute;
  final now = DateTime.utc(2027, 2, 1);
  final old = now.subtract(const Duration(days: 8));
  late Directory root, works, renders;
  late WorkStore store;
  final exported = <String>[];
  const channel = MethodChannel('guangji/camera');
  final messenger =
      TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
  setUp(() async {
    root = await Directory('D:/DevTemp').createTemp('w043b-3a-');
    works = await Directory(p.join(root.path, 'works')).create();
    renders = await Directory(p.join(root.path, 'renders')).create();
    exported.clear();
    store = WorkStore(() async => works, exportPhoto: (id, path) async {
      exported.add(path);
      return {'uri': 'content://media/${exported.length}'};
    });
  });
  tearDown(() async {
    messenger.setMockMethodCallHandler(channel, null);
    await root.delete(recursive: true);
  });
  String name(int n) => 'r_abc_${n.toRadixString(16).padLeft(24, '0')}.jpg';
  Future<File> output(int n, {DateTime? modified}) async {
    final file = await fixture.copy(p.join(renders.path, name(n)));
    await file.setLastModified(modified ?? old);
    return file;
  }

  Future<SavedWork> capture(String id, [File? rendered]) => store.capture(
      id,
      () async => {
            'requestId': id,
            'path': fixture.path,
            if (rendered != null) 'renderedPath': rendered.path,
            if (rendered != null) 'renderStatus': 'ready'
          });
  Future<Map<String, Object>> sweep({Future<void> Function(File)? delete}) =>
      sweepColdStartRenders(root,
          now: now, budget: const Duration(seconds: 5), deleteFile: delete);

  test('ten edits reclaim eight old JPEGs and retain live and backup versions',
      () async {
    final bImage = await output(99);
    await capture('b', bImage);
    var a = await capture('a');
    final original = await File(a.path).readAsBytes();
    var number = 0;
    messenger.setMockMethodCallHandler(channel, (call) async {
      if (call.method == 'getRenderCapabilities') {
        return {
          'supported': true,
          'version': 2,
          'cropSpace': 'normalized_oriented'
        };
      }
      final args = Map<String, dynamic>.from(call.arguments as Map);
      expect(args['inputPath'], a.path);
      final file = await output(++number);
      return {
        ...args,
        'success': true,
        'version': 1,
        'width': 30,
        'height': 20,
        'originalPath': args['inputPath'],
        'renderedPath': file.path
      };
    });
    for (var i = 1; i <= 10; i++) {
      a = await store.commitEdit(a, EditRecipe(exposure: i / 10));
    }
    await store.whenIdle();
    expect(await renders.list().length, 11);
    final stats = await sweep();
    expect(stats['deleted'], 8);
    expect(stats['bytes'], 8 * await fixture.length());
    expect(await renders.list().length, 3);
    expect(await File(p.join(renders.path, name(9))).exists(), isTrue);
    expect(await bImage.exists(), isTrue);
    expect(await File(a.path).readAsBytes(), original);
    expect((await sweep())['deleted'], 0);
    final restarted =
        WorkStore(() async => works, exportPhoto: (id, path) async {
      exported.add(p.normalize(path));
      return {'uri': 'content://media/${exported.length}'};
    });
    final latest =
        (await restarted.load()).singleWhere((w) => w.requestId == 'a');
    expect(p.basename((await restarted.bestPhoto(latest))!), name(10));
    final batch =
        await restarted.exportSelection(latest, WorkExportChoice.both);
    expect(batch.results.every((item) => item.error == null), isTrue);
    expect(exported,
        [p.normalize(a.path), p.normalize(p.join(renders.path, name(10)))]);
  });

  test(
      'old capture render and abandoned temp are reclaimed; recent and unknown stay',
      () async {
    final captureRender = await fixture.copy(
        p.join(renders.path, 'ccd_a1b2c3d4-0000-0000-0000-000000000000.jpg'));
    final temp = File(p.join(renders.path, '.render_109.tmp'));
    await temp.writeAsString('partial JPEG');
    final unknown = await fixture.copy(p.join(renders.path, 'private.jpg'));
    final notJpeg =
        await File(p.join(renders.path, name(55))).writeAsString('unknown');
    for (final file in [captureRender, temp, unknown, notJpeg]) {
      await file.setLastModified(old);
    }
    final recent = await output(10, modified: now);
    final outside = await fixture.copy(p.join(root.path, name(30)));
    final a = await capture('a', outside);
    final result = await sweep();
    expect(result['deleted'], 2);
    for (final file in [unknown, notJpeg, recent, outside, File(a.path)]) {
      expect(await file.exists(), isTrue);
    }
  });

  for (final invalid in ['main', 'backup', 'interrupted', 'draft']) {
    test('$invalid or incomplete index preserves all candidate files',
        () async {
      await capture('a');
      final file = await output(2);
      switch (invalid) {
        case 'main':
          await File(p.join(works.path, '61.json'))
              .writeAsString('{"requestId":"a"}');
        case 'backup':
          await File(p.join(works.path, '61.json.bak')).writeAsString('{');
        case 'interrupted':
          await File(p.join(works.path, '61.json'))
              .copy(p.join(works.path, '61.json.tmp'));
        case 'draft':
          final folder =
              await Directory(p.join(works.path, 'edit_drafts')).create();
          await File(p.join(folder.path, '61.json')).writeAsString('{}');
      }
      expect((await sweep())['deleted'], 0);
      expect(await file.exists(), isTrue);
    });
  }

  test('draft and alternate legacy references protect their files', () async {
    final draftInput = await output(2);
    final backup = await output(3);
    final work = await capture('a');
    final folder = await Directory(p.join(works.path, 'edit_drafts')).create();
    await File(p.join(folder.path, '61.json')).writeAsString(jsonEncode({
      'schemaVersion': 1,
      'requestId': 'a',
      'draft': {
        'requestId': 'a',
        'workId': 'a',
        'recipe': EditRecipe().toJson(),
        'originalReference': draftInput.path
      }
    }));
    await File(p.join(works.path, '61.json.bak')).writeAsString(jsonEncode({
      'requestId': 'a',
      'file': p.basename(work.path),
      'index': {'renderedRelativePath': '../renders/${p.basename(backup.path)}'}
    }));
    expect((await sweep())['deleted'], 0);
    expect(await draftInput.exists(), isTrue);
    expect(await backup.exists(), isTrue);
  });

  test('failure and missing files permit a safe later run', () async {
    final work = await capture('a');
    final file = await output(1);
    final failed = await sweep(delete: (_) async {
      throw const FileSystemException('simulated denial');
    });
    expect(failed['failed'], 1);
    expect(await file.exists(), isTrue);
    expect((await store.load()).single.path, work.path);
    expect((await sweep())['deleted'], 1);
    expect((await sweep())['deleted'], 0);
    await renders.delete();
    expect((await sweep())['deleted'], 0);
  });
}
