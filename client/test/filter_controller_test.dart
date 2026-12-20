import 'dart:async';
import 'dart:io';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_app/camera/filter_controller.dart';
import 'package:photo_app/camera/filter_panel.dart';

const testFilm = FilterChoice('test-film', '测试胶片', true,
    {'id': 'test-film', 'strength': 0.65, 'version': 1});
const testChoices = [cameraFiltersOriginal, testFilm];
const cameraFiltersOriginal = FilterChoice(
    'original', '原色', true, {'id': 'original', 'strength': 0.0, 'version': 1});

Map<String, dynamic> ack(Map<String, dynamic> v) => {
      ...v,
      'applied': true,
      'previewApplied': v['id'] != 'original',
      'applySequence': 1,
      'version': v['version'] ?? 1,
      'lastValid': {'id': 'original', 'strength': 0.0, 'version': 1}
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test(
      'explicit recovery restores saved full strength only with available capability',
      () async {
    final c =
        FilterController(choices: testChoices, apply: (r) async => ack(r));
    await c.restoreRecipe({...testFilm.recipe, 'strength': .37});
    expect(c.selectedId, 'test-film');
    expect(c.percent, 37);
    c.updateChoices(cameraFilters);
    await c.flush();
    expect(c.selectedId, 'original');
    c.updateChoices(testChoices);
    await c.restoreRecipe({...testFilm.recipe, 'strength': .37});
    expect(c.selectedId, 'test-film');
    expect(c.percent, 37);
    c.dispose();
  });
  test(
      'capability refresh preserves draft strength and restore uses the full accepted recipe',
      () async {
    final calls = <Map<String, dynamic>>[];
    final c = FilterController(
        choices: testChoices,
        apply: (v) async {
          calls.add(Map.of(v));
          return ack(v);
        });
    c.select('test-film');
    await c.flush();
    c.setPercent(37);
    c.updateChoices(testChoices);
    await c.flush();
    expect(c.percent, 37);
    await c.restore();
    expect(calls.last['id'], 'test-film');
    expect(calls.last['strength'], .37);
    expect(c.percent, 37);
    c.dispose();
  });
  test(
      'flush includes a draft created while it was awaiting an earlier native request',
      () async {
    final gate = Completer<Map<String, dynamic>>();
    final c = FilterController(
        choices: testChoices,
        apply: (v) async => v['strength'] == .4 ? await gate.future : ack(v));
    c.select('test-film');
    await c.flush();
    c.setPercent(40);
    final flushed = c.flush();
    await Future<void>.delayed(Duration.zero);
    c.setPercent(83);
    gate.complete(ack({...testFilm.recipe, 'strength': .4}));
    await flushed;
    expect(c.accepted['strength'], .83);
    expect(c.applying, isFalse);
    c.dispose();
  });
  test(
      'pipeline not ready preserves native state and a subsequent selection can retry',
      () async {
    var ready = false;
    final c = FilterController(
        choices: testChoices,
        apply: (v) async {
          if (!ready)
            throw PlatformException(
                code: 'PIPELINE_NOT_READY',
                message: 'no GL output',
                details: {
                  'preservedLastValid': true,
                  'lastValid': cameraFiltersOriginal.recipe
                });
          return ack(v);
        });
    c.select('test-film');
    await c.flush();
    expect(c.selectedId, 'original');
    expect(c.error, contains('PIPELINE_NOT_READY'));
    ready = true;
    c.select('test-film');
    await c.flush();
    expect(c.selectedId, 'test-film');
    expect(c.error, isNull);
    c.dispose();
  });
  test('capability query fails closed and can be retried', () async {
    var fail = true;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('guangji/camera'),
            (_) async {
      if (fail) throw PlatformException(code: 'OFFLINE');
      return [
        {
          'id': 'film',
          'name': '胶片',
          'ready': true,
          'previewSupported': true,
          'defaultStrength': .65
        }
      ];
    });
    expect(
        (await loadNativeFilterChoices())
            .where((f) => f.available)
            .map((f) => f.id),
        ['original']);
    fail = false;
    expect(
        (await loadNativeFilterChoices())
            .where((f) => f.id == 'film')
            .single
            .available,
        isTrue);
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('guangji/camera'), null);
  });
  test('non-preview acknowledgement is rejected; preserved lastValid is used',
      () async {
    final c = FilterController(
        choices: testChoices,
        apply: (v) async {
          throw PlatformException(code: 'FILTER_NOT_READY', details: {
            'preservedLastValid': true,
            'lastValid': {'id': 'original', 'strength': 0.0, 'version': 1}
          });
        });
    c.select('test-film');
    await c.flush();
    expect(c.selectedId, 'original');
    expect(c.synchronized, isTrue);
    c.dispose();
    final invalid = FilterController(
        choices: testChoices,
        apply: (v) async => {...ack(v), 'previewApplied': false});
    invalid.select('test-film');
    await invalid.flush();
    expect(invalid.selectedId, 'original');
    expect(invalid.error, isNotNull);
    invalid.dispose();
  });
  test('capability revocation supersedes an in-flight selection', () async {
    final gate = Completer<Map<String, dynamic>>();
    final c = FilterController(
        choices: testChoices,
        apply: (v) async =>
            v['id'] == 'test-film' ? await gate.future : ack(v));
    c.select('test-film');
    await Future<void>.delayed(Duration.zero);
    c.updateChoices(cameraFilters);
    gate.complete(ack(Map.of(testFilm.recipe)));
    await c.flush();
    expect(c.selectedId, 'original');
    c.dispose();
  });
  testWidgets('recent original never replaces three formal style thumbnails',
      (tester) async {
    final choices = filterChoicesFromCapabilities(cameraFilters
        .map((f) => {
              'id': f.id,
              'name': f.name,
              'ready': true,
              'previewSupported': true,
              'thumbnail': f.thumbnail,
              'defaultStrength': f.recipe['strength']
            })
        .toList());
    final c = FilterController(choices: choices, apply: (v) async => ack(v));
    await tester.pumpWidget(MaterialApp(
        home: Scaffold(
            body: FilterPanel(
                controller: c,
                thumbnail: File('test/fixtures/capture.jpg').absolute.path))));
    final paths = tester
        .widgetList<Image>(find.byType(Image))
        .map((i) => i.image)
        .whereType<AssetImage>()
        .map((i) => i.assetName)
        .toList();
    expect(
        paths,
        containsAll([
          'assets/filters/thumbnails/film.png',
          'assets/filters/thumbnails/ccd.png',
          'assets/filters/thumbnails/instant.png'
        ]));
    await tester.pumpWidget(const SizedBox());
    c.dispose();
  });
  test(
      'native normalized strength is authoritative; failed recovery is explicit',
      () async {
    var fail = false;
    final c = FilterController(
        choices: testChoices,
        apply: (v) async {
          if (fail) throw StateError('OFFLINE');
          return ack({...v, 'strength': .42});
        });
    c.select('test-film');
    await c.flush();
    expect(c.percent, 42);
    fail = true;
    c.select('original');
    await c.flush();
    expect(c.selectedId, 'test-film');
    expect(c.synchronized, isFalse);
    expect(c.error, contains('未确认'));
    c.dispose();
  });
  test('new slider draft survives older in-flight native acknowledgement',
      () async {
    final gate = Completer<Map<String, dynamic>>();
    final c = FilterController(
        choices: testChoices,
        apply: (v) async {
          if (v['strength'] == .4) return gate.future;
          return ack(v);
        });
    c.select('test-film');
    await c.flush();
    c.setPercent(40);
    final running = c.flush();
    await Future<void>.delayed(Duration.zero);
    c.setPercent(80);
    gate.complete(ack({...testFilm.recipe, 'strength': .4}));
    await running;
    await c.flush();
    expect(c.percent, 80);
    expect(c.accepted['strength'], .8);
    c.dispose();
  });
  test('native capabilities gate the production catalog', () async {
    var calls = 0;
    final c = FilterController(apply: (v) async {
      calls++;
      return ack(v);
    });
    expect(c.selectedId, 'original');
    expect(c.choices.map((v) => v.id), ['original', 'film', 'ccd', 'instant']);
    expect(c.choices.where((v) => v.available).map((v) => v.id), ['original']);
    c.updateChoices(filterChoicesFromCapabilities([
      {
        'id': 'original',
        'name': '原色',
        'ready': true,
        'previewSupported': true,
        'defaultStrength': 0.0,
        'version': 1,
      },
      {
        'id': 'film',
        'name': '胶片',
        'ready': true,
        'previewSupported': true,
        'defaultStrength': 0.65,
        'version': 1,
      },
      {
        'id': 'ccd',
        'name': 'CCD',
        'ready': true,
        'previewSupported': true,
        'defaultStrength': 0.60,
        'version': 1,
      },
      {
        'id': 'instant',
        'name': '拍立得',
        'ready': true,
        'previewSupported': true,
        'defaultStrength': 0.70,
        'version': 1,
      },
    ]));
    expect(c.choices.where((v) => v.available).map((v) => v.id),
        ['original', 'film', 'ccd', 'instant']);
    c.select('film');
    await c.flush();
    expect(calls, 1);
    expect(c.percent, 65);
    c.setPercent(50);
    await c.flush();
    expect(calls, 2);
    c.select('original');
    await c.flush();
    expect(calls, 3);
    c.dispose();
  });
  test('accepted recipe wins; percent converts to 0..1 and calls are debounced',
      () async {
    final calls = <Map<String, dynamic>>[];
    final c = FilterController(
        choices: testChoices,
        apply: (v) async {
          calls.add(Map.of(v));
          return ack(v);
        });
    c.select('test-film');
    await c.flush();
    expect(c.selectedId, 'test-film');
    expect(c.percent, 65);
    for (var i = 0; i < 50; i++) {
      c.setPercent(i.toDouble());
    }
    expect(calls, hasLength(1));
    await c.flush();
    expect(calls, hasLength(2));
    expect(calls.last['strength'], .49);
    c.setPercent(-20);
    await c.flush();
    expect(c.accepted['strength'], 0);
    c.setPercent(180);
    await c.flush();
    expect(c.accepted['strength'], 1);
    c.select('original');
    await c.flush();
    expect(c.percent, 0);
    c.dispose();
  });
  test('old in-flight request cannot overwrite rapid last selection', () async {
    final gate = Completer<Map<String, dynamic>>();
    final c = FilterController(
        choices: testChoices,
        apply: (v) async =>
            v['id'] == 'test-film' ? await gate.future : ack(v));
    c.select('test-film');
    await Future<void>.delayed(Duration.zero);
    c.select('original');
    gate.complete(ack(Map.of(testFilm.recipe)));
    await c.flush();
    expect(c.selectedId, 'original');
    expect(c.error, isNull);
    c.dispose();
  });
  test('failure rolls native and UI back to last acknowledged state', () async {
    final calls = <String>[];
    final c = FilterController(
        choices: testChoices,
        apply: (v) async {
          calls.add(v['id'] as String);
          if (v['id'] == 'test-film') throw StateError('APPLY_FAILED');
          return ack(v);
        });
    c.select('test-film');
    await c.flush();
    expect(c.selectedId, 'original');
    expect(c.error, isNotNull);
    expect(calls, ['test-film', 'original']);
    expect(c.synchronized, isTrue);
    c.dispose();
  });
  testWidgets('panel selection and strength use native acknowledgements',
      (tester) async {
    final c =
        FilterController(choices: testChoices, apply: (v) async => ack(v));
    await tester.pumpWidget(
        MaterialApp(home: Scaffold(body: FilterPanel(controller: c))));
    expect(find.byType(Slider), findsNothing);
    await tester.tap(find.text('测试胶片'));
    await tester.pump();
    await tester.pump();
    expect(find.byType(Slider), findsOneWidget);
    expect(find.text('强度 65%'), findsOneWidget);
    c.select('original');
    await c.flush();
    await tester.pump();
    expect(find.byType(Slider), findsNothing);
    await tester.pumpWidget(const SizedBox());
    c.dispose();
  });
}
