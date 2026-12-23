import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:photo_app/editor/edit_recipe.dart';
import 'package:photo_app/works/work_export.dart';
import 'package:photo_app/works/work_review_page.dart';
import 'package:photo_app/works/work_store.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  late Directory temp, root, renders;
  late File rendered;
  late WorkStore store;
  late SavedWork work;
  late Map<String, String> gallery;
  late List<String> calls;
  late int writes;
  String? failPath;
  Completer<void>? gate, entered;
  final fixture = File('test/fixtures/capture.jpg').absolute;

  Future<Map<String, dynamic>> export(String id, String path) async {
    final key = p.normalize(path);
    calls.add(key);
    if (entered case final signal? when !signal.isCompleted) signal.complete();
    if (gate != null) await gate!.future;
    if (key == failPath) throw PlatformException(code: 'EXPORT_FAILED');
    final previous = gallery[key];
    return {
      'uri': previous ?? (gallery[key] = 'content://media/${++writes}'),
      'reused': previous != null,
    };
  }

  setUp(() async {
    temp = await Directory('D:/DevTemp').createTemp('w043ar1-');
    root = await Directory(p.join(temp.path, 'works')).create();
    renders = await Directory(p.join(temp.path, 'renders')).create();
    rendered = await fixture.copy(p.join(renders.path, 'first.jpg'));
    gallery = {};
    calls = [];
    writes = 0;
    failPath = null;
    gate = entered = null;
    store = WorkStore(() async => root, exportPhoto: export);
    work = await store.capture(
        'sample',
        () async => {
              'path': fixture.path,
              'renderedPath': rendered.path,
              'renderStatus': 'ready',
              'exportStatus': 'saved',
              'exportUri': 'content://media/old',
            });
    await store.load();
  });
  tearDown(() async => temp.delete(recursive: true));

  for (final choice in WorkExportChoice.values) {
    test(
        'exports only selected files, preserves original bytes: ${choice.name}',
        () async {
      final before = await File(work.path).readAsBytes();
      final outcome = await store.exportSelection(work, choice);
      final original = choice != WorkExportChoice.rendered;
      final finished = choice != WorkExportChoice.original;
      expect(outcome.results.every((item) => item.error == null), isTrue);
      expect(calls, [
        if (original) p.normalize(work.path),
        if (finished) p.normalize(rendered.path)
      ]);
      expect(
          outcome.results.map((item) => item.uri).toSet().length, calls.length);
      expect(await File(work.path).readAsBytes(), before);
      expect(await store.load(), hasLength(1));
      final restored = (await WorkStore(() async => root).load()).single;
      expect(restored.metadata!['originalExportStatus'],
          original ? 'saved' : null);
      expect(
          restored.index['renderedExportUri'],
          finished
              ? gallery[p.normalize(rendered.path)]
              : 'content://media/old');
    });
  }

  for (final first in [WorkExportChoice.original, WorkExportChoice.rendered]) {
    test(
        'both adds only missing copy after ${first.name}, repeated taps share a job',
        () async {
      await store.exportSelection(work, first);
      final firstJob = store.exportSelection(work, WorkExportChoice.both);
      expect(
          identical(
              firstJob, store.exportSelection(work, WorkExportChoice.both)),
          isTrue);
      expect((await firstJob).results.where((r) => r.reused), hasLength(1));
      await store.exportSelection(work, WorkExportChoice.both);
      expect(writes, 2);
      gallery.remove(p.normalize(rendered.path));
      expect(
          (await store.exportSelection(work, WorkExportChoice.rendered))
              .results
              .single
              .reused,
          isFalse);
      expect(writes, 3);
    });
  }

  for (final missing in WorkExportKind.values) {
    test('missing ${missing.name} never replaces the other photo', () async {
      await (missing == WorkExportKind.original ? File(work.path) : rendered)
          .delete();
      final result = await store.exportSelection(work, WorkExportChoice.both);
      expect(result.results.singleWhere((r) => r.kind == missing).error,
          isA<StateError>());
      expect(
          result.results.singleWhere((r) => r.kind != missing).uri, isNotNull);
      expect(writes, 1);
    });
  }

  test('both saves a shared source once and preserves both states', () async {
    final record = File(p.setExtension(work.path, '.json'));
    final data = jsonDecode(await record.readAsString()) as Map;
    (data['metadata'] as Map)['renderedPath'] = work.path;
    await record.writeAsString(jsonEncode(data));
    final result = await store.exportSelection(work, WorkExportChoice.both);
    expect(result.sameFile, isTrue);
    expect(result.results.map((r) => r.uri).toSet(), hasLength(1));
    expect(writes, 1);
  });

  test('partial failure keeps successful copy and retry adds only failed copy',
      () async {
    failPath = p.normalize(rendered.path);
    final result = await store.exportSelection(work, WorkExportChoice.both);
    expect(result.results.first.uri, isNotNull);
    expect(result.results.last.error, isA<PlatformException>());
    failPath = null;
    final retry = await store.exportSelection(work, WorkExportChoice.both);
    expect(retry.results.first.reused, isTrue);
    expect(retry.results.last.error, isNull);
    expect(writes, 2);
  });

  test(
      'successive filters always use original bytes and only latest render state updates',
      () async {
    final before = await File(work.path).readAsBytes();
    await store.exportSelection(work, WorkExportChoice.original);
    final originalUri = gallery[p.normalize(work.path)];
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('guangji/camera'),
            (call) async {
      if (call.method == 'getRenderCapabilities') {
        return {
          'supported': true,
          'version': 2,
          'cropSpace': 'normalized_oriented'
        };
      }
      final args = Map<String, dynamic>.from(call.arguments as Map);
      expect(p.normalize(args['inputPath'] as String), p.normalize(work.path));
      final output =
          await fixture.copy(p.join(renders.path, "${args['renderId']}.jpg"));
      return {
        ...args,
        'success': true,
        'renderedPath': output.path,
        'originalPath': args['inputPath'],
        'version': 1,
        'cropWidth': 20,
        'cropHeight': 20,
        'width': 20,
        'height': 30
      };
    });
    gate = Completer<void>();
    entered = Completer<void>();
    final oldExport = store.exportSelection(work, WorkExportChoice.rendered);
    await entered!.future;
    final priorCaptureRecipe = work.metadata!['filterRecipe'];
    final outputs = <String>{};
    for (final (id, strength) in [
      ('film', .37),
      ('ccd', .82),
      ('instant', .25),
      ('instant', .8),
      ('instant', 0.0),
      ('ccd', .82),
      ('film', .37),
      ('original', 0.0)
    ]) {
      work = await store.commitEdit(
          work,
          EditRecipe(
              crop: const Rect.fromLTWH(0, .125, 1, .75),
              cropPreset: CropPreset.square,
              contrast: .1,
              filter: {'id': id, 'version': 1, 'strength': strength}));
      expect(work.metadata!['editRenderReceipt']['cropPreset'], 'square');
      expect(outputs.add(work.metadata!['renderedPath'] as String), isTrue);
      expect(await File(work.path).readAsBytes(), before);
      expect(work.metadata!['originalExportUri'], originalUri);
      expect(work.metadata!['filterRecipe'], priorCaptureRecipe);
    }
    gate!.complete();
    await oldExport;
    expect(
        (await store.load()).single.metadata!['exportStatus'], 'not_exported');
    await store.exportSelection(work, WorkExportChoice.both);
    expect(writes, 3);
    expect(gallery[p.normalize(work.metadata!['renderedPath'] as String)],
        isNotNull);
    final restoredStore = WorkStore(() async => root);
    final reloaded = (await restoredStore.load()).single;
    expect(
        (await restoredStore.loadEditSession(reloaded)).committedRecipe!.filter,
        {'id': 'original', 'version': 1, 'strength': 0.0});
    expect(await File(reloaded.path).readAsBytes(), before);
    expect((await restoredStore.loadEditSession(reloaded)).initial.cropPreset,
        CropPreset.square);
    expect(reloaded.metadata!['originalExportUri'], originalUri);
  });

  testWidgets(
      'detail switches image, shows all choices, and cancel/back cause no export',
      (tester) async {
    await tester.pumpWidget(
        MaterialApp(home: WorkReviewPage(work: work, store: store)));
    await tester.pump();
    String displayed() =>
        (tester.widget<Image>(find.byType(Image)).image as FileImage).file.path;
    expect(p.normalize(displayed()), p.normalize(rendered.path));
    await tester.tap(find.text('看原片'));
    await tester.pump();
    expect(p.normalize(displayed()), p.normalize(work.path));
    for (final byBack in [false, true]) {
      await tester.tap(find.byTooltip('保存到相册'));
      await tester.pumpAndSettle();
      for (final label in ['保存成片', '保存原片', '同时保存两张', '取消']) {
        expect(find.text(label), findsOneWidget);
      }
      if (byBack) {
        await tester.binding.handlePopRoute();
      } else {
        await tester.tap(find.text('取消'));
      }
      await tester.pumpAndSettle();
    }
    expect(calls, isEmpty);
    expect(p.normalize(displayed()), p.normalize(work.path));
  });
}
