import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:photo_app/editor/edit_recipe.dart';
import 'package:photo_app/editor/editor_controller.dart';
import 'package:photo_app/editor/editor_render_adapter.dart';
import 'package:photo_app/editor/crop_surface.dart';
import 'package:photo_app/editor/photo_editor_page.dart';
import 'package:photo_app/works/work_store.dart';
import 'package:photo_app/works/work_gallery_page.dart';
import 'package:photo_app/works/work_review_page.dart';

String hex(String id) =>
    utf8.encode(id).map((b) => b.toRadixString(16).padLeft(2, '0')).join();
Future<void> warm(WidgetTester tester, SavedWork w) async {
  await tester.runAsync(() async {
    if (!await File(w.path).exists()) return;
    final ready = Completer<void>();
    final stream = ResizeImage(FileImage(File(w.path)),
            width: 1280, height: 1280, policy: ResizeImagePolicy.fit)
        .resolve(ImageConfiguration.empty);
    final listener = ImageStreamListener((info, sync) {
      if (!ready.isCompleted) ready.complete();
    }, onError: (Object error, StackTrace? stack) {
      if (!ready.isCompleted) ready.completeError(error, stack);
    });
    stream.addListener(listener);
    await ready.future.timeout(const Duration(seconds: 10));
    stream.removeListener(listener);
  });
}

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp, root, cache;
  late WorkStore store;
  late File thumb;
  final source = File('test/fixtures/capture.jpg').absolute;
  setUp(() async {
    temp = await Directory('D:/DevTemp').createTemp('w042-a-');
    root = await Directory(p.join(temp.path, 'works')).create();
    cache = await Directory(p.join(temp.path, 'cache')).create();
    thumb = await source.copy(p.join(cache.path, 'thumb.jpg'));
    store = WorkStore(() async => root,
        thumbnailDirectory: () async => cache,
        createThumbnail: (a, b) async => thumb.path);
  });
  tearDown(() async {
    await temp.delete(recursive: true);
  });
  Future<SavedWork> photo(String id, {bool recipe = true}) => store.capture(
      id,
      () async => {
            'requestId': id,
            'path': source.path,
            if (recipe)
              'filterRecipe': {'id': 'ccd', 'version': 1, 'strength': .8157},
            'renderStatus': 'ready',
            'renderedPath': thumb.path,
            'filterAppliedToCapture': false
          });
  EditDraft draft(SavedWork w, EditSession s, EditRecipe r) => EditDraft(
      workId: w.requestId,
      requestId: w.requestId,
      originalReference: s.originalReference,
      recipe: r,
      updatedAt: DateTime.utc(2026),
      captureRecipe: s.captureRecipe,
      committedAtEntry: s.committedRecipe);
  Future<void> settle(WidgetTester tester) async {
    for (var i = 0; i < 200; i++) {
      await tester.pump(const Duration(milliseconds: 16));
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
      if (i >= 10 &&
          find.byType(CircularProgressIndicator).evaluate().isEmpty &&
          find.text('保存中…').evaluate().isEmpty &&
          !tester.binding.hasScheduledFrame) break;
    }
    await tester.pumpAndSettle();
  }

  Future<T> disk<T>(WidgetTester tester, Future<T> Function() operation) async {
    var done = false;
    T? value;
    Object? error;
    StackTrace? stack;
    await tester.runAsync(() async {
      unawaited(operation().then((result) {
        value = result;
        done = true;
      }, onError: (Object e, StackTrace s) {
        error = e;
        stack = s;
        done = true;
      }));
    });
    for (var i = 0; i < 300 && !done; i++) {
      await tester.pump();
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
    }
    expect(done, isTrue,
        reason: 'file I/O must complete while Flutter frames continue');
    if (error != null) Error.throwWithStackTrace(error!, stack!);
    return value as T;
  }

  Future<void> close(WidgetTester tester) async {
    await tester.pumpWidget(const SizedBox());
    await settle(tester);
    await disk(tester, store.whenIdle);
  }

  Future<void> openEditor(WidgetTester tester, SavedWork w) async {
    await warm(tester, w);
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: Builder(
                builder: (context) => TextButton(
                    onPressed: () => Navigator.of(context).push(
                        MaterialPageRoute(
                            builder: (_) =>
                                PhotoEditorPage(work: w, store: store))),
                    child: const Text('详情入口'))))));
    await tester.tap(find.text('详情入口'));
    await settle(tester);
  }

  test(
      'normalized color boundaries, tool retention, neutral reset and entry/original restore are distinct',
      () {
    final start = EditRecipe(
        filter: {'id': 'film', 'version': 1, 'strength': .3678},
        exposure: .2,
        crop: const Rect.fromLTWH(.1, .1, .8, .8));
    final c = EditorController(start);
    c.select(EditTool.exposure);
    c.setValue(9);
    expect(c.current.exposure, 1);
    c.select(EditTool.contrast);
    c.setValue(-9);
    expect(c.current.contrast, -1);
    c.select(EditTool.exposure);
    expect(c.value, 1);
    c.resetCurrent();
    expect(c.current.exposure, 0);
    expect(c.current.contrast, -1);
    c.restoreEntry();
    expect(c.current.same(start), isTrue);
    expect(c.dirty, isFalse);
    c.restoreOriginal();
    expect(c.current.filter['id'], 'original');
    expect(c.current.crop, const Rect.fromLTWH(0, 0, 1, 1));
    expect(c.current.exposure, 0);
    expect(start.filter['id'], 'film');
    c.setValue(double.nan);
    expect(c.current.exposure, 0);
    c.dispose();
    expect(() => EditRecipe(exposure: double.infinity), throwsFormatException);
  });
  test(
      'fast preview updates converge on latest choice and disposed controllers stop timers',
      () async {
    final c = EditorController(EditRecipe());
    c.select(EditTool.saturation);
    for (var i = 0; i < 200; i++) {
      c.setValue(i / 199 * 2 - 1);
    }
    await Future<void>.delayed(const Duration(milliseconds: 60));
    expect(c.preview.saturation, 1);
    expect(c.current.saturation, 1);
    c.saved();
    expect(c.dirty, isFalse);
    c.dispose();
  });
  test(
      'draft roundtrip freezes capture recipe and keeps UI protocol separate from formal native rendering',
      () {
    final map = {'id': 'ccd', 'strength': .8157, 'version': 1};
    final r = EditRecipe(filter: map);
    map['strength'] = .1;
    expect(r.filter['strength'], .8157);
    expect(() => r.filter['id'] = 'original', throwsUnsupportedError);
    final d = EditDraft(
        workId: 'a',
        requestId: 'a',
        originalReference: '61.jpg',
        recipe: r,
        updatedAt: DateTime.utc(2026),
        captureRecipe: map);
    final result = EditDraft.fromJson(
        jsonDecode(jsonEncode(d.toJson())) as Map<String, dynamic>);
    expect(result.recipe.same(r), isTrue);
    expect(result.toJson()['hasUnsavedChanges'], isFalse);
    final adapter = EditorRenderAdapter();
    expect(adapter.supportsFormalRender, isFalse);
    expect(() => adapter.formalRequest(r), throwsUnsupportedError);
    expect(adapter.previewMatrix(EditRecipe()), [
      1.0,
      0.0,
      0.0,
      0.0,
      0.0,
      0.0,
      1.0,
      0.0,
      0.0,
      0.0,
      0.0,
      0.0,
      1.0,
      0.0,
      0.0,
      0.0,
      0.0,
      0.0,
      1.0,
      0.0
    ]);
    expect(
        () =>
            EditRecipe.fromJson({...r.toJson(), 'cropSpace': 'screen_pixels'}),
        throwsFormatException);
  });
  test('free crop movement and all corners stay in normalized image bounds',
      () {
    const rect = Rect.fromLTWH(.15, .2, .7, .6);
    for (final corner in CropCorner.values) {
      for (final point in [
        const Offset(-3, -3),
        const Offset(3, 3),
        const Offset(.4, .6)
      ]) {
        final r = CropMath.resize(rect, corner, point);
        expect(r.left, greaterThanOrEqualTo(0));
        expect(r.top, greaterThanOrEqualTo(0));
        expect(r.right, lessThanOrEqualTo(1));
        expect(r.bottom, lessThanOrEqualTo(1));
        expect(r.width, greaterThan(0));
        expect(r.height, greaterThan(0));
      }
    }
    final moved = CropMath.move(rect, const Offset(3, -3));
    expect(moved.right, 1);
    expect(moved.top, 0);
    expect(moved.size, rect.size);
  });
  test(
      'portrait and landscape aspect locks use oriented-photo coordinates, not black margins',
      () {
    for (final size in [const Size(3000, 4000), const Size(4000, 3000)]) {
      for (final name in ['原始', '1:1', '4:3', '16:9']) {
        final ratio = CropMath.ratio(name, size)!;
        final r = CropMath.fitRatio(
            const Rect.fromLTWH(0, 0, 1, 1), ratio, size.aspectRatio);
        expect(r.width * size.width / (r.height * size.height),
            closeTo(ratio, 1e-9));
        final resized = CropMath.resize(
            r, CropCorner.bottomRight, const Offset(2, 2),
            ratio: ratio, imageAspect: size.aspectRatio);
        expect(resized.width * size.width / (resized.height * size.height),
            closeTo(ratio, 1e-9));
      }
    }
    final image =
        CropMath.imageRect(const Size(400, 300), const Size(400, 600));
    expect(image, const Rect.fromLTWH(0, 150, 400, 300));
    for (final point in [const Offset(.25, .75), const Offset(.8, .1)]) {
      final display = Offset(image.left + point.dx * image.width,
          image.top + point.dy * image.height);
      expect(
          Offset((display.dx - image.left) / image.width,
              (display.dy - image.top) / image.height),
          point);
    }
  });
  test(
      'per-work draft persistence/reload does not create works or modify originals and capture metadata',
      () async {
    final a = await photo('a'), b = await photo('b');
    final s = await store.loadEditSession(a);
    final record = File(p.join(root.path, '${hex('a')}.json'));
    final before = await record.readAsBytes();
    final jpeg = await File(a.path).readAsBytes();
    await store.saveEditDraft(
        a, draft(a, s, s.initial.copy(exposure: .7, contrast: -.2)));
    final restart = WorkStore(() async => root);
    final loaded = await restart.loadEditSession(a);
    expect(loaded.draft!.recipe.exposure, .7);
    expect(loaded.draft!.captureRecipe!['strength'], .8157);
    expect((await restart.loadEditSession(b)).draft, isNull);
    expect((await restart.load()).length, 2);
    expect(await record.readAsBytes(), before);
    expect(await File(a.path).readAsBytes(), jpeg);
    expect(loaded.committedRecipe, isNull);
  });
  test(
      'committed edit recipe is read separately and is not overwritten by draft saving or discard',
      () async {
    final w = await photo('committed');
    final file = File(p.join(root.path, '${hex('committed')}.json'));
    final data = jsonDecode(await file.readAsString()) as Map;
    data['editing'] = {'committedRecipe': EditRecipe(exposure: .1).toJson()};
    await file.writeAsString(jsonEncode(data));
    final s = await store.loadEditSession(w);
    expect(s.initial.exposure, .1);
    await store.saveEditDraft(w, draft(w, s, s.initial.copy(exposure: .5)));
    await store.discardEditDraft(w);
    final loaded = await WorkStore(() async => root).loadEditSession(w);
    expect(loaded.draft, isNull);
    expect(loaded.committedRecipe!.exposure, .1);
    expect(loaded.captureRecipe!['id'], 'ccd');
  });
  test(
      'discard tombstone wins over stale backup and corrupt draft never affects the photo',
      () async {
    final w = await photo('discard');
    final s = await store.loadEditSession(w);
    await store.saveEditDraft(w, draft(w, s, s.initial.copy(saturation: .5)));
    await store.discardEditDraft(w);
    final file =
        File(p.join(root.path, 'edit_drafts', '${hex(w.requestId)}.json'));
    expect(await File('${file.path}.bak').exists(), isTrue);
    expect(
        (await WorkStore(() async => root).loadEditSession(w)).draft, isNull);
    await file.writeAsString('{truncated');
    final bad = await WorkStore(() async => root).loadEditSession(w);
    expect(bad.draft, isNull);
    expect(bad.warning, isNotNull);
    expect(await File(w.path).exists(), isTrue);
    expect((await store.load()).length, 1);
  });
  test(
      'foreign request IDs and original references cannot overwrite another work draft',
      () async {
    final a = await photo('first'), b = await photo('second');
    final sa = await store.loadEditSession(a),
        sb = await store.loadEditSession(b);
    await expectLater(
        store.saveEditDraft(a, draft(b, sb, sb.initial.copy(exposure: .4))),
        throwsStateError);
    await store.saveEditDraft(a, draft(a, sa, sa.initial.copy(exposure: .2)));
    expect((await store.loadEditSession(b)).draft, isNull);
  });
  test('draft write failure preserves existing JPEG and index', () async {
    final w = await photo('failure');
    final s = await store.loadEditSession(w);
    final bytes = await File(w.path).readAsBytes();
    await File(p.join(root.path, 'edit_drafts')).writeAsString('blocked');
    await expectLater(
        store.saveEditDraft(w, draft(w, s, s.initial.copy(exposure: .3))),
        throwsA(isA<FileSystemException>()));
    expect(await File(w.path).readAsBytes(), bytes);
    expect((await store.load()).single.requestId, w.requestId);
  });
  testWidgets(
      'gallery detail enters editor, keeps tool values, and save writes only a draft',
      (tester) async {
    tester.view.physicalSize = const Size(390, 844);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    late SavedWork work;
    await tester.runAsync(() async {
      work = await photo('editor');
      await store.load();
    });
    await warm(tester, work);
    var nativeRenders = 0;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('guangji/camera'),
            (call) async {
      if (call.method == 'renderPhoto') nativeRenders++;
      return null;
    });
    await tester.pumpWidget(MaterialApp(home: WorkGalleryPage(store: store)));
    await settle(tester);
    await tester.tap(find.byKey(ValueKey('work-${work.requestId}')));
    await settle(tester);
    expect(find.byType(WorkReviewPage), findsOneWidget);
    await tester.tap(find.byTooltip('编辑照片'));
    await settle(tester);
    expect(find.byType(PhotoEditorPage), findsOneWidget);
    expect(find.textContaining('交互预览'), findsOneWidget);
    await tester.tap(find.text('曝光'));
    await settle(tester);
    tester
        .widget<Slider>(find.byKey(const ValueKey('edit-exposure')))
        .onChanged!(.6);
    await settle(tester);
    await tester.tap(find.text('对比度'));
    await settle(tester);
    expect(
        tester
            .widget<Slider>(find.byKey(const ValueKey('edit-contrast')))
            .value,
        0);
    await tester.tap(find.text('曝光'));
    await settle(tester);
    expect(
        tester
            .widget<Slider>(find.byKey(const ValueKey('edit-exposure')))
            .value,
        .6);
    await tester.tap(find.text('保存草稿'));
    await settle(tester);
    expect(find.byType(PhotoEditorPage), findsNothing);
    expect(
        (await disk(tester, () => store.loadEditSession(work)))
            .draft!
            .recipe
            .exposure,
        .6);
    expect((await disk(tester, store.load)).length, 1);
    expect(nativeRenders, 0);
    expect(find.byType(WorkReviewPage), findsOneWidget);
    expect(tester.takeException(), isNull);
    await close(tester);
  });
  testWidgets(
      'Android back prompts only for changes, discard cannot be recovered, old photos still edit',
      (tester) async {
    late SavedWork work;
    await tester.runAsync(() async {
      work = await photo('old', recipe: false);
      await store.load();
    });
    await openEditor(tester, work);
    await tester.tap(find.text('曝光'));
    await settle(tester);
    tester
        .widget<Slider>(find.byKey(const ValueKey('edit-exposure')))
        .onChanged!(.5);
    await settle(tester);
    await tester.binding.handlePopRoute();
    await settle(tester);
    expect(find.text('保留编辑草稿？'), findsOneWidget);
    await tester.tap(find.text('继续编辑'));
    await settle(tester);
    expect(find.byType(PhotoEditorPage), findsOneWidget);
    await tester.tap(find.byTooltip('取消编辑'));
    await settle(tester);
    await tester.tap(find.text('放弃修改'));
    await settle(tester);
    expect(find.byType(PhotoEditorPage), findsNothing);
    expect(
        (await disk(tester, () => store.loadEditSession(work))).draft, isNull);
    await tester.tap(find.text('详情入口'));
    await settle(tester);
    await tester.tap(find.byTooltip('取消编辑'));
    await settle(tester);
    expect(find.text('保留编辑草稿？'), findsNothing);
    expect(find.byType(PhotoEditorPage), findsNothing);
    await close(tester);
  });
  testWidgets(
      'missing original disables draft saving and leaves the existing rendered photo intact',
      (tester) async {
    late SavedWork work;
    await tester.runAsync(() async {
      work = await photo('missing');
      await File(work.path).delete();
      await store.load();
    });
    await openEditor(tester, work);
    expect(find.textContaining('原片已丢失'), findsOneWidget);
    expect(
        tester
            .widget<TextButton>(find.widgetWithText(TextButton, '保存草稿'))
            .onPressed,
        isNull);
    expect(await disk(tester, thumb.exists), isTrue);
    await close(tester);
  });
  testWidgets(
      'crop handles ignore letterbox starts and move the image-normalized rectangle',
      (tester) async {
    tester.view.physicalSize = const Size(400, 700);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    var crop = const Rect.fromLTWH(.2, .2, .6, .6);
    var changes = 0;
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: StatefulBuilder(
                builder: (context, setState) => CropSurface(
                    image: const ColoredBox(color: Colors.blue),
                    imageSize: const Size(400, 300),
                    crop: crop,
                    ratio: null,
                    active: true,
                    onChanged: (next) {
                      setState(() => crop = next);
                      changes++;
                    })))));
    final surface = find.byKey(const ValueKey('editor-crop-surface'));
    final area = tester.getRect(surface);
    final image =
        CropMath.imageRect(const Size(400, 300), area.size).shift(area.topLeft);
    await tester.dragFrom(
        Offset(image.center.dx, area.top + 2), const Offset(30, 0));
    await tester.pump();
    expect(changes, 0);
    await tester.dragFrom(image.center, const Offset(30, 20));
    await tester.pump();
    expect(changes, greaterThan(0));
    expect(crop.left, greaterThan(.2));
    expect(crop.right, lessThanOrEqualTo(1));
    await close(tester);
  });
}
