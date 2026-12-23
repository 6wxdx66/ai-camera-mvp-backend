import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_app/local_mock.dart';
import 'package:photo_app/main.dart';

void main() {
  test('offline suggestions omit all legacy score fields', () async {
    final result = await LocalMock.analyze();
    expect(result.keys.where((key) => key.contains('score')), isEmpty);
    expect(AnalyzeResult.fromJson(result).suggestions, isNotEmpty);
  });

  test('legacy scores and labels do not affect analysis suggestions', () {
    for (final oldFields in <Map<String, dynamic>>[
      {},
      {'score': null},
      {'score': 96, 'score_before': 12, 'score_after': 96},
    ]) {
      final result = AnalyzeResult.fromJson({
        ...oldFields,
        'summary': '构图很稳。向右移动半步。',
        'suggestions': [
          {'text': '靠近光源'}
        ],
        'overlay': {'image_width': 1000, 'image_height': 750},
      });
      expect(result.summary, '向右移动半步。');
      expect(result.suggestions, hasLength(1));
      expect(result.imageHeight, 750);
    }
  });

  testWidgets('compact analysis shows both photos and advice without scoring',
      (tester) async {
    tester.view.physicalSize = const Size(360, 720);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    final path = File('test/fixtures/capture.jpg').absolute.path;
    const picker = MethodChannel('plugins.flutter.io/image_picker');
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(picker, (call) async {
      expect(call.method, 'pickImage');
      return path;
    });
    addTearDown(() => messenger.setMockMethodCallHandler(picker, null));
    await tester.pumpWidget(const MaterialApp(home: HomePage()));
    for (final side in ['before', 'after']) {
      final pick = find.byKey(ValueKey('pick-$side'));
      await tester.scrollUntilVisible(pick, 180);
      await tester.ensureVisible(pick);
      await tester.pumpAndSettle();
      await tester.tap(pick);
      await tester.pumpAndSettle();
      await tester.tap(find.text('从相册选'));
      await tester.pumpAndSettle();
      final analyze = find.byKey(ValueKey('analyze-$side'));
      await tester.ensureVisible(analyze);
      await tester.tap(analyze);
      await tester.pumpAndSettle();
      expect(find.byType(PhotoWithOverlay), findsWidgets);
      expect(
          find.textContaining(RegExp(r'\d+ 分|评分|对比结果|看看前后差别')), findsNothing);
    }
    expect(find.byType(ExpansionTile), findsWidgets);
    final before = find.byKey(const ValueKey('analyze-before'));
    await tester.scrollUntilVisible(before, -180);
    await tester.ensureVisible(before);
    expect(tester.widget<FilledButton>(before).onPressed, isNotNull,
        reason: 'selecting the after photo retains the before photo');
    expect(tester.takeException(), isNull);
  });
}
