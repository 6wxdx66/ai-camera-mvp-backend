import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_app/camera/filter_controller.dart';
import 'package:photo_app/camera/filter_panel.dart';

const testFilm = FilterChoice('test-film', '测试胶片', true,
    {'id': 'test-film', 'strength': 0.65, 'version': 1});
const testChoices = [cameraFiltersOriginal, testFilm];
const cameraFiltersOriginal = FilterChoice(
    'original', '原色', true, {'id': 'original', 'strength': 0.0, 'version': 1});

void main() {
  test(
      'native normalized strength is authoritative; failed recovery is explicit',
      () async {
    var fail = false;
    final c = FilterController(
        choices: testChoices,
        apply: (v) async {
          if (fail) throw StateError('OFFLINE');
          return {...v, 'strength': .42};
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
          return v;
        });
    c.select('test-film');
    await c.flush();
    c.setPercent(40);
    final running = c.flush();
    await Future<void>.delayed(Duration.zero);
    c.setPercent(80);
    gate.complete({...testFilm.recipe, 'strength': .4});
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
      return v;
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
          return v;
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
        apply: (v) async => v['id'] == 'test-film' ? await gate.future : v);
    c.select('test-film');
    await Future<void>.delayed(Duration.zero);
    c.select('original');
    gate.complete(Map.of(testFilm.recipe));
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
          return v;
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
    final c = FilterController(choices: testChoices, apply: (v) async => v);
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
