import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:path/path.dart' as p;
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_app/works/work_store.dart';
import 'package:photo_app/works/work_gallery_page.dart';
import 'package:photo_app/works/work_review_page.dart';
import 'package:photo_app/works/work_thumbnail.dart';

String encoded(String id) =>
    utf8.encode(id).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
final fixture = File('test/fixtures/capture.jpg').absolute;

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp, root, cache;
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 8; i++) {
      await tester.pump();
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 15)));
    }
    await tester.pumpAndSettle();
  }

  setUp(() async {
    temp = await Directory('D:/DevTemp').createTemp('w041-');
    root = await Directory('${temp.path}/works').create();
    cache = await Directory('${temp.path}/cache').create();
  });
  tearDown(() async {
    await temp.delete(recursive: true);
  });
  Future<SavedWork> capture(WorkStore store, String id,
          {String? time, Map<String, dynamic>? extra}) =>
      store.capture(
          id,
          () async => {
                'requestId': id,
                'path': fixture.path,
                if (time != null) 'createdAt': time,
                ...?extra
              });
  Future<File> legacy(String id,
      {Map<String, dynamic>? metadata,
      bool original = true,
      String? time}) async {
    if (original) await fixture.copy('${root.path}/${encoded(id)}.jpg');
    final file = File('${root.path}/${encoded(id)}.json');
    await file.writeAsString(jsonEncode({
      'requestId': id,
      'file': '${encoded(id)}.jpg',
      'metadata': metadata,
      if (time != null) 'createdAt': time
    }));
    return file;
  }

  test(
      '120 captures are isolated, replay deduplicates, actual time sorts, restart and warm load retain index',
      () async {
    var directories = 0;
    final store = WorkStore(() async {
      directories++;
      return root;
    });
    final watch = Stopwatch()..start();
    await Future.wait(List.generate(
        120,
        (i) => capture(store, 'shot-$i',
            time: DateTime.utc(2026, 1, 1)
                .add(Duration(seconds: i))
                .toIso8601String())));
    await capture(store, 'shot-50', time: '2099-01-01T00:00:00Z');
    final works = await store.load();
    expect(works.length, 120);
    expect(works.first.requestId, 'shot-119');
    expect(works.last.requestId, 'shot-0');
    expect(works.map((w) => w.path).toSet().length, 120);
    final count = directories;
    await store.load();
    expect(directories, count);
    final reloaded = await WorkStore(() async => root).load();
    expect(reloaded.map((w) => w.requestId), works.map((w) => w.requestId));
    expect(reloaded.first.index['originalRelativePath'],
        isNot(contains(root.path)));
    print(
        'W04.1 120 synthetic capture/write + cold/warm index + restart: ${watch.elapsedMilliseconds}ms (desktop, not device)');
  });

  test(
      'W01-W03 migration is repeatable, keeps bytes and unknowns, relocates known private render path',
      () async {
    await legacy('w01');
    await legacy('recipe', metadata: {
      'filterRecipe': {'id': 'film', 'version': 1, 'strength': .3678}
    });
    final renders = await Directory('${temp.path}/renders').create();
    final rendered = await fixture.copy('${renders.path}/saved.jpg');
    await legacy('ready', metadata: {
      'renderedPath': '/data/user/0/old/files/renders/saved.jpg',
      'renderStatus': 'ready',
      'filterRecipe': {'id': 'ccd', 'version': 1, 'strength': .8157}
    });
    await legacy('missing-original',
        original: false,
        metadata: {'renderedPath': rendered.path, 'renderStatus': 'ready'});
    await legacy('missing-render', metadata: {
      'renderedPath': '/data/user/0/old/files/renders/missing.jpg',
      'renderStatus': 'ready'
    });
    final before =
        await File('${root.path}/${encoded('w01')}.jpg').readAsBytes();
    final store = WorkStore(() async => root);
    final items = await store.load();
    expect(items.length, 5);
    final first = items.firstWhere((w) => w.requestId == 'w01');
    expect(first.index['capturedAt'], isNull);
    expect(first.index['filterId'], isNull);
    expect(first.index['originalWidth'], isNull);
    expect(await File(first.path).readAsBytes(), before);
    expect(
        await store.bestPhoto(
            items.firstWhere((w) => w.requestId == 'missing-original')),
        p.normalize(rendered.path));
    final missing = items.firstWhere((w) => w.requestId == 'missing-render');
    expect(await store.bestPhoto(missing), missing.path);
    final ready = items.firstWhere((w) => w.requestId == 'ready');
    expect(ready.index['renderedRelativePath'],
        '../renders/saved.jpg'.replaceAll('/', Platform.pathSeparator));
    final record = File('${root.path}/${encoded('ready')}.json');
    final bytes = await record.readAsBytes();
    expect(
        (jsonDecode(await record.readAsString()) as Map)['schemaVersion'], 2);
    expect((await WorkStore(() async => root).load()).length, 5);
    expect(await record.readAsBytes(), bytes);
    expect(await rendered.exists(), isTrue);
  });

  test(
      'interrupted primary recovers backup; pending-only record recovers; replay never replaces original',
      () async {
    final file = await legacy('recover');
    await file.copy('${file.path}.bak');
    await file.writeAsString('{broken');
    final pending = await legacy('pending');
    await pending.rename('${pending.path}.tmp');
    final store = WorkStore(() async => root);
    expect((await store.load()).length, 2);
    expect(store.loadWarnings, isNotEmpty);
    expect(await file.exists(), isTrue);
    expect(await pending.exists(), isTrue);
    final original = File('${root.path}/${encoded('recover')}.jpg');
    final bytes = await original.readAsBytes();
    await file.delete();
    await capture(store, 'recover');
    expect(await original.readAsBytes(), bytes);
    expect((await WorkStore(() async => root).load()).length, 2);
  });

  test('unrecoverable record is retained and does not hide healthy works',
      () async {
    await legacy('good');
    final bad = File('${root.path}/bad.json');
    await bad.writeAsString('{bad');
    final store = WorkStore(() async => root);
    expect((await store.load()).single.requestId, 'good');
    expect(store.loadWarnings, isNotEmpty);
    expect(await bad.readAsString(), '{bad');
  });

  test(
      'render completion updates one indexed work and keeps capture order and independent paths',
      () async {
    final output = await fixture.copy('${temp.path}/result.jpg');
    final gate = Completer<void>();
    final store = WorkStore(() async => root, renderPhoto: (path, r, id) async {
      await gate.future;
      return {
        'requestId': id,
        'path': output.path,
        'recipeId': r['id'],
        'version': r['version'],
        'strength': r['strength'],
        'renderApplied': true,
        'width': 100,
        'height': 200
      };
    });
    final older =
        await capture(store, 'older', time: '2026-01-01T00:00:00Z', extra: {
      'filterRecipe': {'id': 'film', 'version': 1, 'strength': .5}
    });
    final job = store.render(older);
    await capture(store, 'newer', time: '2026-01-02T00:00:00Z');
    gate.complete();
    final done = await job;
    final works = await store.load();
    expect(works.map((w) => w.requestId), ['newer', 'older']);
    expect(done.index['renderStatus'], 'ready');
    expect(done.index['renderWidth'], 100);
    expect(done.index['renderedRelativePath'],
        isNot(done.index['originalRelativePath']));
    expect(
        (await WorkStore(() async => root).load())
            .last
            .metadata!['renderedPath'],
        p.normalize(output.path));
  });

  test(
      'thumbnail loss rebuilds, concurrent calls merge, rendered source invalidates previous cache',
      () async {
    var calls = 0;
    final sources = <String>[];
    final output = await fixture.copy('${temp.path}/render.jpg');
    final store = WorkStore(() async => root,
        thumbnailDirectory: () async => cache,
        createThumbnail: (source, key) async {
          calls++;
          sources.add(source);
          await Future<void>.delayed(Duration.zero);
          return (await fixture.copy('${cache.path}/thumb-$calls.jpg')).path;
        },
        renderPhoto: (path, r, id) async => {
              'requestId': id,
              'path': output.path,
              'recipeId': r['id'],
              'version': 1,
              'strength': r['strength'],
              'renderApplied': true
            });
    final work = await capture(store, 'thumb', extra: {
      'filterRecipe': {'id': 'ccd', 'version': 1, 'strength': .82}
    });
    final paths =
        await Future.wait([store.thumbnail(work), store.thumbnail(work)]);
    expect(calls, 1);
    expect(paths.toSet().length, 1);
    await store.thumbnail(work);
    expect(calls, 1);
    await File(paths.first!).delete();
    await store.thumbnail(work);
    expect(calls, 2);
    final done = await store.render(work);
    await store.thumbnail(done);
    expect(calls, 3);
    expect(sources.last, p.normalize(output.path));
    expect((await store.load()).single.index['thumbnailRoot'], 'cache');
  });

  test(
      'legacy absolute original resolves to a relative private index without changing JPEG',
      () async {
    final file = await legacy('absolute');
    final data = jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    final original = File('${root.path}/${encoded('absolute')}.jpg');
    data['file'] = original.path;
    await file.writeAsString(jsonEncode(data));
    final before = await original.readAsBytes();
    final item = (await WorkStore(() async => root).load()).single;
    expect(p.normalize(item.path), p.normalize(original.path));
    expect(item.index['originalRelativePath'], '${encoded('absolute')}.jpg');
    expect(await original.readAsBytes(), before);
  });

  test(
      'legacy rendered JPEG with unknown recipe/status remains viewable and exportable without inventing render success',
      () async {
    final rendered = await fixture.copy('${temp.path}/legacy.jpg');
    await legacy('unknown-render', metadata: {'renderedPath': rendered.path});
    var renders = 0;
    final store = WorkStore(() async => root, renderPhoto: (a, b, c) async {
      renders++;
      throw StateError('must not re-render legacy JPEG');
    }, exportPhoto: (id, path) async {
      expect(id, 'unknown-render');
      expect(p.normalize(path), p.normalize(rendered.path));
      return {'uri': 'content://media/legacy'};
    });
    final work = (await store.load()).single;
    expect(await store.bestPhoto(work), p.normalize(rendered.path));
    final exported = await store.export(work);
    expect(renders, 0);
    expect(exported.index['renderStatus'], 'unknown');
    expect(exported.metadata!['renderApplied'], isNull);
    expect(exported.metadata!['exportStatus'], 'saved');
  });

  test('rendered thumbnail supersedes an unfinished original thumbnail',
      () async {
    final gate = Completer<void>();
    final started = Completer<void>();
    final output = await fixture.copy('${temp.path}/rendered.jpg');
    var count = 0;
    final store = WorkStore(() async => root,
        thumbnailDirectory: () async => cache,
        createThumbnail: (source, key) async {
          final number = ++count;
          if (number == 1) {
            started.complete();
            await gate.future;
          }
          return (await fixture.copy('${cache.path}/race-$number.jpg')).path;
        },
        renderPhoto: (path, r, id) async => {
              'requestId': id,
              'path': output.path,
              'recipeId': r['id'],
              'version': 1,
              'strength': r['strength'],
              'renderApplied': true
            });
    final work = await capture(store, 'race', extra: {
      'filterRecipe': {'id': 'film', 'version': 1, 'strength': .5}
    });
    final old = store.thumbnail(work);
    await started.future;
    final rendered = await store.render(work);
    final latest = await store.thumbnail(rendered);
    expect(latest, endsWith('race-2.jpg'));
    gate.complete();
    expect(await old, isNull);
    expect((await store.load()).single.index['thumbnailRelativePath'],
        'race-2.jpg');
  });

  testWidgets('empty gallery is compact and can return to camera',
      (tester) async {
    final store = WorkStore(() async => root);
    await tester.runAsync(store.load);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                    onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(
                            builder: (_) => WorkGalleryPage(store: store))),
                    child: const Text('拍摄'))))));
    await tester.tap(find.text('拍摄'));
    await settle(tester);
    expect(find.text('还没有照片'), findsOneWidget);
    expect(find.text('拍下你的第一张照片'), findsOneWidget);
    await tester.tap(find.text('返回拍摄'));
    await settle(tester);
    expect(find.text('拍摄'), findsOneWidget);
  });

  testWidgets(
      '120-work grid builds lazily, correct detail and swipe, zoom protects paging, return preserves scroll',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    late WorkStore store;
    late List<SavedWork> works;
    await tester.runAsync(() async {
      store = WorkStore(() async => root,
          thumbnailDirectory: () async => cache,
          createThumbnail: (source, key) async =>
              (await fixture.copy('${cache.path}/${key.hashCode}.jpg')).path);
      for (var i = 0; i < 120; i++) {
        await capture(store, 'grid-$i',
            time: DateTime.utc(2026, 1, 1)
                .add(Duration(seconds: i))
                .toIso8601String());
      }
      works = await store.load();
    });
    await tester.pumpWidget(MaterialApp(home: WorkGalleryPage(store: store)));
    await settle(tester);
    expect(find.byType(WorkThumbnail).evaluate().length, lessThan(120));
    final grid = tester.widget<GridView>(find.byType(GridView));
    expect(
        (grid.gridDelegate as SliverGridDelegateWithFixedCrossAxisCount)
            .crossAxisCount,
        3);
    await tester.drag(find.byType(GridView), const Offset(0, -600));
    await settle(tester);
    final position = tester
        .state<ScrollableState>(find.byType(Scrollable).first)
        .position
        .pixels;
    final firstVisible = find.byType(InkWell).hitTestable().first;
    final key = tester.widget<InkWell>(firstVisible).key as ValueKey;
    final id = (key.value as String).substring(5);
    final index = works.indexWhere((w) => w.requestId == id);
    await tester.tap(firstVisible);
    await settle(tester);
    final review = tester
        .widget<WorkReviewPage>(find.byType(WorkReviewPage).hitTestable());
    expect(review.work.requestId, id);
    await tester.drag(find.byType(PageView), const Offset(-250, 0));
    await settle(tester);
    expect(
        tester
            .widget<WorkReviewPage>(find.byType(WorkReviewPage).hitTestable())
            .work
            .requestId,
        works[index + 1].requestId);
    final visible = tester
        .widget<WorkReviewPage>(find.byType(WorkReviewPage).hitTestable());
    visible.onZoomChanged!(true);
    await tester.pump();
    expect(tester.widget<PageView>(find.byType(PageView)).physics,
        isA<NeverScrollableScrollPhysics>());
    visible.onZoomChanged!(false);
    await tester.pump();
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await settle(tester);
    expect(
        tester
            .state<ScrollableState>(find.byType(Scrollable).first)
            .position
            .pixels,
        position);
    await tester.pumpWidget(const SizedBox());
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
  });

  testWidgets(
      'missing original and rendered files show a friendly detail error without crashing',
      (tester) async {
    await tester.pumpWidget(MaterialApp(
        home: WorkReviewPage(
            work: SavedWork('missing', '${root.path}/gone.jpg', {
      'renderStatus': 'ready',
      'renderedPath': '${root.path}/gone-render.jpg'
    }))));
    await tester.runAsync(() async {
      await Future<void>.delayed(const Duration(milliseconds: 50));
    });
    await settle(tester);
    expect(find.textContaining('文件已丢失'), findsOneWidget);
    expect(tester.takeException(), isNull);
  });
}
