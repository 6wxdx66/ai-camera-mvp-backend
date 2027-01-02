import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_app/camera/camera_preview_page.dart';
import 'package:photo_app/camera/pose_reference_overlay.dart';
import 'package:photo_app/camera/shot_guidance.dart';
import 'package:photo_app/main.dart';
import 'package:photo_app/works/work_store.dart';
import 'package:photo_app/camera/filter_controller.dart';
import 'dart:io';
import 'dart:async';
import 'dart:convert';
import 'package:photo_app/works/work_review_page.dart';
import 'package:photo_app/works/work_gallery_page.dart';
import 'package:photo_app/editor/photo_editor_page.dart';
import 'package:photo_app/vision/vision_pose_overlay.dart';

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
  Future<void> drainStore(WidgetTester tester, WorkStore store) async {
    var idle = false;
    await tester.runAsync(() async {
      unawaited(store.whenIdle().then((_) {
        idle = true;
      }));
    });
    for (var i = 0; i < 200 && !idle; i++) {
      await tester.pump();
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
    }
    expect(idle, isTrue,
        reason:
            'background file handles must finish before deleting test data');
  }

  const camera = MethodChannel('guangji/camera');
  const permission = MethodChannel('flutter.baseflow.com/permissions/methods');
  var granted = false;
  var fallback = false;
  var failStart = false;
  var starts = 0;
  var stops = 0;
  var listens = 0;
  var cancels = 0;
  var viewCreates = 0;
  var expectedLens = 'back';
  Completer<Map<String, dynamic>>? captureGate;
  Completer<Map<String, dynamic>>? startGate;
  Map<String, dynamic> nativeRecipe = {};
  final focusCalls = <Map<dynamic, dynamic>>[];

  setUp(() {
    granted = false;
    fallback = false;
    captureGate = null;
    startGate = null;
    nativeRecipe = Map.of(cameraFilters.first.recipe);
    focusCalls.clear();
    failStart = false;
    starts = stops = listens = cancels = viewCreates = 0;
    expectedLens = 'back';
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(permission, (call) async {
      if (call.method == 'requestPermissions') return {1: granted ? 1 : 0};
      return granted ? 1 : 0;
    });
    messenger.setMockMethodCallHandler(SystemChannels.platform_views,
        (call) async {
      if (call.method == 'create') {
        viewCreates++;
        return 1;
      }
      if (call.method == 'resize')
        return {
          'width': call.arguments['width'],
          'height': call.arguments['height']
        };
      return null;
    });
    messenger.setMockMethodCallHandler(camera, (call) async {
      if (call.method == 'setControls' &&
          (call.arguments as Map).containsKey('focusX')) {
        focusCalls.add(call.arguments as Map);
      }
      if (call.method == 'getFilterCapabilities')
        return cameraFilters
            .map((f) => {
                  'id': f.id,
                  'name': f.name,
                  'ready': true,
                  'previewSupported': f.id == 'original' || !fallback,
                  'defaultStrength': f.recipe['strength'],
                  'version': 1,
                  'thumbnail': f.thumbnail,
                })
            .toList();
      if (call.method == 'setFilter') {
        nativeRecipe = Map<String, dynamic>.from(call.arguments as Map);
        return ack(nativeRecipe);
      }
      if (call.method == 'start') {
        starts++;
        expectSync((call.arguments as Map)['lens'], expectedLens);
        if (failStart) throw PlatformException(code: 'CAMERA_START_FAILED');
        if (startGate != null) return startGate!.future;
        return {
          'sessionId': 'test-$starts',
          'previewFirstFrame': true,
          'maxZoom': 4.0,
          'filterPreviewUnavailable': fallback
        };
      }
      if (call.method == 'stop') stops++;
      if (call.method == 'capture') {
        if (captureGate != null) return captureGate!.future;
        return {
          'path': File('test/fixtures/capture.jpg').absolute.path,
          'requestId': (call.arguments as Map)['requestId'],
          'recipeId': nativeRecipe['id'],
          'strength': nativeRecipe['strength'],
          'filterRecipe': Map.of(nativeRecipe),
          'filterAppliedToPreview': nativeRecipe['id'] != 'original',
          'filterAppliedToCapture': false
        };
      }
      return null;
    });
    messenger.setMockMethodCallHandler(
        const MethodChannel('guangji/camera/events'), (call) async {
      if (call.method == 'listen') listens++;
      if (call.method == 'cancel') cancels++;
      return null;
    });
  });
  tearDown(() => debugDefaultTargetPlatformOverride = null);

  testWidgets(
      'debug calibration cancels back to the same camera and keeps diagnostic controls',
      (tester) async {
    granted = true;
    final root = Directory.systemTemp.createTempSync('calibration-cancel-');
    addTearDown(() => root.deleteSync(recursive: true));
    final ports =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    const paths = MethodChannel('plugins.flutter.io/path_provider');
    ports.setMockMethodCallHandler(paths, (_) async => root.path);
    addTearDown(() => ports.setMockMethodCallHandler(paths, null));
    await tester.pumpWidget(const MaterialApp(home: CameraPreviewPage()));
    for (var i = 0; i < 14; i++) {
      await tester.pump();
    }
    await tester.tap(find.byTooltip('AI视觉诊断'));
    await tester.pumpAndSettle();
    expect(find.byTooltip('复制AI视觉诊断'), findsOneWidget);
    await tester.scrollUntilVisible(find.text('坐标校准').hitTestable(), 45);
    await tester.runAsync(() async {
      await tester.tap(find.text('坐标校准'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pumpAndSettle();
    expect(find.text('返回取景'), findsOneWidget);
    await tester.tap(find.text('返回取景'));
    await tester.pumpAndSettle();
    await tester
        .runAsync(() => Future<void>.delayed(const Duration(milliseconds: 30)));
    await tester.pumpAndSettle();
    expect(starts, 1);
    expect(viewCreates, 1);
    expect(
        tester
            .widget<FloatingActionButton>(find.byType(FloatingActionButton))
            .onPressed,
        isNotNull);
    expect(find.byTooltip('复制点按坐标'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  void sendCameraEvent(WidgetTester tester, Object? event) {
    tester.binding.channelBuffers.push('guangji/camera/events',
        const StandardMethodCodec().encodeSuccessEnvelope(event), (_) {});
  }

  final visionWire = jsonDecode(
          File('test/fixtures/w05_b1_native_events.json').readAsStringSync())
      as List;
  Map<String, Object?> visionEvent(int index, String session, int sequence,
          {int? geometry, int? frame}) =>
      {
        ...Map<String, Object?>.from(visionWire[index] as Map),
        'sessionId': session,
        'eventSeq': sequence,
        if (geometry != null) 'geometryId': geometry,
        if (frame != null) 'frameId': frame,
      };

  testWidgets(
      'pose overlay shares preview bounds, preserves taps and clears with vision state',
      (tester) async {
    granted = true;
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(920, 600));
    String? copied;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData')
        copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    Future<void> send(Object event) async {
      sendCameraEvent(tester, event);
      await tester.pump();
    }

    final surface = find.byKey(const ValueKey('preview-focus-surface'));
    final paint = find.byWidgetPredicate((widget) =>
        widget is CustomPaint && widget.painter is VisionOverlayPainter);
    VisionOverlayScene? scene() =>
        (tester.widget<CustomPaint>(paint).painter as VisionOverlayPainter)
            .scene(tester.getSize(paint));
    await tester.pumpWidget(const MaterialApp(home: CameraPreviewPage()));
    for (var i = 0; i < 16; i++) {
      await tester.pump();
    }
    expect(paint, findsNothing);
    final guidance = find.byType(ShotGuidanceOverlay);
    expect(tester.widget<ShotGuidanceOverlay>(guidance).guidance, isNull);
    expect(tester.widget<ShotGuidanceOverlay>(guidance).alignment, isNull);
    expect(tester.widget<ShotGuidanceOverlay>(guidance).enabled, isFalse);
    expect(find.byType(PoseReferenceOverlay), findsNothing);
    expect(find.byTooltip('关闭拍摄引导'), findsNothing);
    final view = tester.getRect(surface);
    expect(view.left, greaterThan(0));
    final w = (view.width * tester.view.devicePixelRatio).round();
    final h = (view.height * tester.view.devicePixelRatio).round();
    final geometry = visionEvent(10, 'test-1', 2)
      ..['previewSizePx'] = [w, h]
      ..['contentRectPx'] = [0, 10, w, h - 10]
      ..['toPreviewPx'] = [w, 0, 0, 0, h, 0, 0, 0, 1];
    await send(visionEvent(0, 'test-1', 1));
    await send(geometry);
    await send(visionEvent(4, 'test-1', 3));
    await tester.tap(find.byTooltip('AI视觉诊断'));
    await tester.pump();
    await tester.tap(find.text('人体框'));
    await tester.pump();
    await tester.tap(find.text('关键点'));
    await tester.pump();
    expect(tester.getRect(paint), view);
    expect(scene()!.subjects.single.points.length, 2);
    await tester.tap(find.byTooltip('复制AI视觉诊断'));
    await tester.pump();
    final overlay = (jsonDecode(copied!) as Map)['overlay'] as Map;
    expect(overlay['geometryId'], 1);
    expect(overlay['drawnSubjectCount'], 1);
    expect(overlay['drawnPointCount'], 2);
    expect(overlay['visibleLogicalRect'][1], greaterThan(0));
    final trace = (jsonDecode(copied!) as Map)['timeline'] as Map;
    expect(
        (trace['events'] as List).any((e) =>
            e['eventType'] == 'overlayVisible' &&
            e['drawableAtLastPaint'] == true),
        isTrue);
    await tester.tap(find.byTooltip('关闭视觉诊断'));
    await tester.pump();
    expect(scene()!.subjects, hasLength(1));
    await tester.tapAt(view.center);
    await tester.pump();
    expect(focusCalls, hasLength(1));
    expect(find.byTooltip('关闭拍摄引导'), findsNothing);
    await send(visionEvent(5, 'test-1', 4, frame: 8));
    expect(scene()!.subjects, hasLength(1));
    await send(visionEvent(2, 'test-1', 5, frame: 7));
    expect(scene()!.subjects, isEmpty);
    await send(visionEvent(4, 'test-1', 6, frame: 9));
    expect(scene()!.subjects, hasLength(1));
    await tester.pump(const Duration(milliseconds: 450));
    expect(scene()!.subjects, isEmpty);
    await send(visionEvent(4, 'test-1', 7, frame: 10));
    await send({...geometry, 'geometryId': 2, 'eventSeq': 8});
    expect(scene()!.subjects, isEmpty);
    await send(visionEvent(4, 'test-1', 9, geometry: 2, frame: 11));
    expect(scene()!.subjects, hasLength(1));
    await send({'previewRecovering': true, 'sessionId': 'test-1'});
    expect(scene(), isNull);
    expect(viewCreates, 1);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
      'diagnostic header remains actionable on compact portrait and landscape',
      (tester) async {
    granted = true;
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(320, 510));
    await tester.pumpWidget(const MaterialApp(home: CameraPreviewPage()));
    for (var i = 0; i < 12; i++) {
      await tester.pump();
    }
    await tester.tap(find.byTooltip('AI视觉诊断'));
    await tester.pump();
    for (final size in [
      const Size(320, 510),
      const Size(600, 300),
      const Size(480, 260)
    ]) {
      await tester.binding.setSurfaceSize(size);
      for (var i = 0; i < 15; i++) {
        await tester.pump();
      }
      expect(find.byTooltip('复制AI视觉诊断').hitTestable(), findsOneWidget);
      expect(find.byTooltip('关闭视觉诊断').hitTestable(), findsOneWidget);
      expect(find.byTooltip('拍照').hitTestable(), findsOneWidget);
      expect(find.byTooltip('切换镜头').hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
    await tester.tap(find.byTooltip('关闭视觉诊断'));
    await tester.pump();
    expect(find.byTooltip('关闭视觉诊断'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
      'early vision handshake and private debug clipboard use a single camera subscription',
      (tester) async {
    granted = true;
    startGate = Completer();
    String? copied;
    final messenger =
        TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
    messenger.setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData')
        copied = (call.arguments as Map)['text'] as String;
      return null;
    });
    addTearDown(() =>
        messenger.setMockMethodCallHandler(SystemChannels.platform, null));
    await tester.pumpWidget(const MaterialApp(home: CameraPreviewPage()));
    for (var i = 0; i < 16; i++) {
      await tester.pump();
    }
    expect(listens, 1);
    expect(find.text('AI视觉诊断'), findsNothing);
    sendCameraEvent(tester, visionEvent(0, 'live', 1));
    await tester.pump();
    sendCameraEvent(tester, visionEvent(1, 'live', 2));
    await tester.pump();
    final debugFixture = (jsonDecode(
            File('test/fixtures/w06_0_debug_vision_results.json')
                .readAsStringSync()) as List)
        .first['debug'];
    sendCameraEvent(
        tester,
        visionEvent(4, 'live', 3)
          ..['imagePath'] = '/private/secret.jpg'
          ..['debug'] = debugFixture);
    await tester.pump();
    startGate!.complete({'sessionId': 'live', 'previewFirstFrame': true});
    for (var i = 0; i < 12; i++) {
      await tester.pump();
    }
    final initialViews = viewCreates;
    await tester.tap(find.byTooltip('AI视觉诊断'));
    await tester.pump();
    expect(find.textContaining('部分识别'), findsOneWidget);
    expect(find.textContaining('人数 1 · 有效点 2'), findsOneWidget);
    final copy = find.byTooltip('复制AI视觉诊断');
    await tester.tap(copy);
    await tester.pump();
    final json = jsonDecode(copied!) as Map;
    expect(json['sessionId'], 'live');
    expect(json['geometry']['geometryId'], json['currentResult']['geometryId']);
    expect(json['currentResult']['frameId'], 3);
    expect(find.text('复制完整AI诊断'), findsOneWidget);
    expect(json['buildStage'], 'W05.5-C1');
    expect(json['guidanceEligibility']['fullBody']['state'], 'unavailable');
    expect(json['poseValidity']['state'], 'insufficientEvidence');
    expect(json['timeline']['events'], isNotEmpty);
    expect(json['timeline']['summaryOnly'], isNull);
    expect(json['guidanceEvidence'], isNot(contains('records')));
    expect(json['timeline']['version'], 2);
    expect(json['timeline']['round'], 1);
    expect(json['currentResult']['subjects'].first['boxSource'], 'poseDerived');
    expect(copied, isNot(contains('secret.jpg')));
    expect(copied, isNot(contains('inFrameLikelihood')));
    await tester.scrollUntilVisible(find.text('稳定显示'), 40);
    await tester.tap(find.text('稳定显示'));
    await tester.pump();
    await tester.scrollUntilVisible(find.text('紧凑诊断'), 40);
    await tester.tap(find.text('紧凑诊断'));
    await tester.pump();
    await tester.tap(copy);
    await tester.pump();
    final stableJson = jsonDecode(copied!) as Map;
    expect(stableJson['distanceMeasurement'], json['distanceMeasurement']);
    final stableOverlay = stableJson['overlay'] as Map;
    expect(stableOverlay['stability']['mode'], 'stabilized');
    expect(stableOverlay['stability']['frameId'], 3);
    expect(stableOverlay['stability']['pointDeltas']['nose'], [0, 0]);
    await tester.tap(find.byTooltip('关闭视觉诊断'));
    await tester.pump();
    expect(find.byTooltip('复制AI视觉诊断'), findsNothing);
    expect(find.text('部分识别 · 2点'), findsOneWidget);
    await tester.tap(find.byTooltip('AI视觉诊断'));
    await tester.pump();
    await tester.scrollUntilVisible(find.text('原始识别'), 40);
    await tester.tap(find.text('原始识别'));
    await tester.pump();
    await tester.tap(copy);
    await tester.pump();
    expect((jsonDecode(copied!) as Map)['overlay']['stability']['mode'], 'raw');
    final summary = find.text('复制摘要（不含事件明细）');
    sendCameraEvent(tester, visionEvent(4, 'live', 4, frame: 4));
    await tester.pump();
    await tester.scrollUntilVisible(summary.hitTestable(), 40);
    await tester.tap(copy);
    await tester.pump();
    final fullBeforeSummary = jsonDecode(copied!) as Map;
    await tester.tap(summary.hitTestable());
    await tester.pump();
    final summaryJson = jsonDecode(copied!) as Map;
    expect(summaryJson['timeline']['summaryOnly'], true);
    expect(summaryJson['timeline'], isNot(contains('events')));
    expect(copied, isNot(contains('inFrameLikelihood')));
    expect(
        summaryJson['guidanceEvidence'], fullBeforeSummary['guidanceEvidence']);
    expect(summaryJson['poseValidity'], fullBeforeSummary['poseValidity']);
    expect(summaryJson['currentResult'], fullBeforeSummary['currentResult']);
    expect(summaryJson['distanceMeasurement'],
        fullBeforeSummary['distanceMeasurement']);
    expect(summaryJson['distanceMeasurement'], isNot(contains('records')));
    const document = MethodChannel('guangji/debug_vision_document');
    addTearDown(() => messenger.setMockMethodCallHandler(document, null));
    Map? exported;
    messenger.setMockMethodCallHandler(document, (call) async {
      final bytes = (call.arguments as Map)['bytes'] as List<int>;
      exported = jsonDecode(utf8.decode(bytes)) as Map;
      return 'cancelled';
    });
    final export = find.text('导出AI诊断文件');
    await tester.ensureVisible(export);
    await tester.pump();
    await tester.tap(export.hitTestable());
    await tester.pump();
    expect(exported?['document']['kind'], 'completeRetainedTimeline');
    expect(exported?['timeline']['events'], isNotEmpty);
    expect(exported?['guidanceEvidence']['records'], isA<List>());
    final distance = exported!['distanceMeasurement'] as Map;
    expect(distance['records'], isNotEmpty);
    expect(distance['records'].last['frameId'], 4);
    expect(distance['records'].last['formalEnabled'], isFalse);
    expect(
        exported?['guidanceEligibility']['fullBody']['state'], 'unavailable');
    await tester.scrollUntilVisible(find.text('全关').hitTestable(), -40);
    await tester.tap(find.text('全关'));
    await tester.pump();
    await tester.tap(find.byTooltip('关闭视觉诊断'));
    await tester.pump();
    expect(find.text('部分识别 · 2点'), findsNothing);
    expect(starts, 1);
    sendCameraEvent(tester, {'type': 'vision.result', 'version': 1});
    await tester.pump();
    sendCameraEvent(tester, visionEvent(6, 'live', 5, frame: 5));
    await tester.pump();
    expect(
        tester
            .widget<FloatingActionButton>(find.byType(FloatingActionButton))
            .onPressed,
        isNotNull);
    expect(viewCreates, initialViews);
    await tester.pumpWidget(const SizedBox());
    await tester.pump(const Duration(seconds: 2));
    expect(cancels, 1);
    expect(tester.takeException(), isNull);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('lens, zoom and native recovery clear the old visual result',
      (tester) async {
    granted = true;
    Future<void> settle() async {
      for (var i = 0; i < 15; i++) {
        await tester.pump(const Duration(milliseconds: 16));
      }
    }

    Future<void> send(Object event) async {
      sendCameraEvent(tester, event);
      await tester.pump();
    }

    await tester.pumpWidget(const MaterialApp(home: CameraPreviewPage()));
    await settle();
    await tester.tap(find.byTooltip('AI视觉诊断'));
    await tester.pump();
    await send(visionEvent(0, 'test-1', 1));
    await send(visionEvent(1, 'test-1', 2));
    await send(visionEvent(4, 'test-1', 3));
    expect(find.textContaining('人数 1'), findsOneWidget);
    expectedLens = 'front';
    await tester.tap(find.byTooltip('切换镜头').hitTestable());
    await settle();
    expect(starts, 2);
    expect(listens, 1);
    await send(visionEvent(4, 'test-1', 20, frame: 20));
    expect(find.textContaining('人数 1'), findsNothing);
    await send(visionEvent(0, 'test-2', 1));
    await send(visionEvent(1, 'test-2', 2));
    await send(visionEvent(4, 'test-2', 3));
    expect(find.textContaining('人数 1'), findsOneWidget);
    await tester.tap(find.text('1.0×').hitTestable());
    await tester.pump();
    tester.widget<Slider>(find.byType(Slider)).onChanged!(2);
    await settle();
    await send(visionEvent(4, 'test-2', 4, frame: 4));
    expect(find.textContaining('等待有效几何'), findsOneWidget);
    await send(visionEvent(1, 'test-2', 5, geometry: 2));
    await send(visionEvent(4, 'test-2', 6, geometry: 2, frame: 5));
    expect(find.textContaining('人数 1'), findsOneWidget);

    await send({'previewRecovering': true, 'sessionId': 'test-2'});
    expect(find.textContaining('人数 1'), findsNothing);
    await send(visionEvent(0, 'recovered', 1));
    await send(visionEvent(1, 'recovered', 2));
    await send({
      'previewRecovered': true,
      'filterPreviewUnavailable': true,
      'cameraRecovered': true,
      'previousSessionId': 'test-2',
      'capabilities': {'sessionId': 'recovered'}
    });
    await send(visionEvent(2, 'recovered', 3));
    expect(find.textContaining('分析成功，无人'), findsOneWidget);
    expect(find.text('重试实时滤镜'), findsOneWidget);
    expect(
        tester
            .widget<FloatingActionButton>(find.byType(FloatingActionButton))
            .onPressed,
        isNotNull);
    expect(starts, 2);
    expect(viewCreates, 1);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  testWidgets(
      'long press previews original, never focuses, and restores precise shutter recipe',
      (tester) async {
    granted = true;
    await tester.pumpWidget(const MaterialApp(home: CameraPreviewPage()));
    for (var i = 0; i < 16; i++) {
      await tester.pump();
    }
    await tester.tap(find.byTooltip('滤镜'));
    await tester.pump();
    await tester.tap(find.text('胶片'));
    for (var i = 0; i < 8; i++) {
      await tester.pump();
    }
    final rect =
        tester.getRect(find.byKey(const ValueKey('preview-focus-surface')));
    final gesture = await tester.startGesture(
        rect.topLeft + Offset(rect.width * .4, rect.height * .24));
    await tester.pump(const Duration(milliseconds: 600));
    for (var i = 0; i < 8; i++) {
      await tester.pump();
    }
    expect(find.text('原图'), findsOneWidget);
    expect(nativeRecipe['id'], 'original');
    expect(
        tester
            .widget<FloatingActionButton>(find.byType(FloatingActionButton))
            .onPressed,
        isNull);
    expect(focusCalls, isEmpty);
    await gesture.up();
    for (var i = 0; i < 10; i++) {
      await tester.pump();
    }
    expect(find.text('原图'), findsNothing);
    expect(nativeRecipe['id'], 'film');
    expect(nativeRecipe['strength'], .65);
    expect(
        tester
            .widget<FloatingActionButton>(find.byType(FloatingActionButton))
            .onPressed,
        isNotNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  testWidgets(
      'persistent GL fallback keeps shutter; explicit retry recovers actual capability',
      (tester) async {
    granted = true;
    fallback = true;
    await tester.pumpWidget(const MaterialApp(home: CameraPreviewPage()));
    for (var i = 0; i < 20; i++) {
      await tester.pump();
    }
    expect(find.text('重试实时滤镜'), findsOneWidget);
    expect(
        tester
            .widget<FloatingActionButton>(find.byType(FloatingActionButton))
            .onPressed,
        isNotNull);
    Future<void> retry() async {
      await tester.runAsync(() async {
        await tester.tap(find.text('重试实时滤镜'));
        await Future<void>.delayed(const Duration(milliseconds: 60));
      });
      for (var i = 0; i < 12; i++) {
        await tester.pump();
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)));
      }
    }

    await retry();
    expect(starts, 2);
    expect(find.text('重试实时滤镜'), findsOneWidget);
    fallback = false;
    await retry();
    expect(starts, 3);
    expect(find.text('重试实时滤镜'), findsNothing);
    await tester.tap(find.byTooltip('滤镜'));
    await tester.pump();
    expect(
        tester.widget<InkWell>(find.byKey(const ValueKey('filter-film'))).onTap,
        isNotNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
  testWidgets(
      'background cancels startup and late result cannot replace resumed session',
      (tester) async {
    granted = true;
    final late = Completer<Map<String, dynamic>>();
    startGate = late;
    await tester.pumpWidget(const MaterialApp(home: CameraPreviewPage()));
    for (var i = 0; i < 12; i++) {
      await tester.pump();
    }
    expect(starts, 1);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    await tester.pump();
    startGate = null;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    for (var i = 0; i < 16; i++) {
      await tester.pump();
    }
    expect(starts, 2);

    late.complete({'sessionId': 'obsolete', 'previewFirstFrame': true});
    for (var i = 0; i < 8; i++) {
      await tester.pump();
    }
    expect(
        tester
            .widget<FloatingActionButton>(find.byType(FloatingActionButton))
            .onPressed,
        isNotNull);
    expect(stops, greaterThanOrEqualTo(1));
    for (var i = 0; i < 2; i++) {
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
      tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      for (var j = 0; j < 20; j++) {
        await tester.pump(const Duration(milliseconds: 1));
      }
      expect(starts, 3 + i);
      expect(
          tester
              .widget<FloatingActionButton>(find.byType(FloatingActionButton))
              .onPressed,
          isNotNull);
    }
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
      'binding without a confirmed first frame never enables the shutter and can retry',
      (tester) async {
    granted = true;
    startGate = Completer<Map<String, dynamic>>();
    await tester.pumpWidget(const MaterialApp(home: CameraPreviewPage()));
    for (var i = 0; i < 10; i++) {
      await tester.pump();
    }
    expect(starts, 1);
    expect(
        tester
            .widget<FloatingActionButton>(find.byType(FloatingActionButton))
            .onPressed,
        isNull);
    startGate!
        .complete({'sessionId': 'bound-only', 'previewFirstFrame': false});
    for (var i = 0; i < 8; i++) {
      await tester.pump();
    }
    expect(find.textContaining('未收到预览首帧确认'), findsOneWidget);
    startGate = null;
    await tester.tap(find.text('重试启动相机'));
    for (var i = 0; i < 12; i++) {
      await tester.pump();
    }
    expect(
        tester
            .widget<FloatingActionButton>(find.byType(FloatingActionButton))
            .onPressed,
        isNotNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
      'custom filter survives repeated review returns; each photo copies its own recipe',
      (tester) async {
    granted = true;
    final root = Directory('D:/DevTemp').createTempSync('w031-r2-review-');
    final store = WorkStore(() async => root);
    String? clipboard;
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, (call) async {
      if (call.method == 'Clipboard.setData')
        clipboard = call.arguments['text'] as String;
      return null;
    });
    Future<void> settle() async {
      for (var i = 0; i < 8; i++) {
        await tester.pump();
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 25)));
      }
    }

    await tester.pumpWidget(MaterialApp(
        home: CameraPreviewPage(
            returnPhoto: false,
            workStore: store,
            analysisBuilder: (_) =>
                const Scaffold(body: Text('r2-analysis')))));
    await settle();
    await tester.tap(find.byTooltip('滤镜'));
    await settle();
    final savedIds = <String>[];
    for (final item in [('胶片', 'film', 37.0), ('CCD', 'ccd', 82.0)]) {
      await tester.tap(find.text(item.$1));
      await settle();
      final slider =
          tester.widget<Slider>(find.byKey(const ValueKey('filter-strength')));
      slider.onChanged!(item
          .$3); // Leave the debounced request pending and immediately press shutter.
      await tester.runAsync(() async {
        await tester.tap(find.byTooltip('拍照'));
        await Future<void>.delayed(const Duration(milliseconds: 150));
      });
      await settle();
      expect(find.byType(CameraPreviewPage), findsOneWidget);
      await tester.runAsync(() async {
        final records = await store.load();
        final newest = records.first;
        savedIds.add(newest.requestId);
        expect(newest.metadata!['recipeId'], item.$2);
        expect(newest.metadata!['strength'], closeTo(item.$3 / 100, .00001));
        expect(newest.metadata!['filterAppliedToCapture'], isFalse);
      });
      await settle();
      expect(find.byTooltip('最近一张照片'), findsOneWidget);
      await tester.runAsync(() async {
        await tester.tap(find.byTooltip('最近一张照片'));
        await Future<void>.delayed(const Duration(milliseconds: 80));
      });
      await settle();
      await tester.pumpAndSettle();
      expect(find.byType(WorkGalleryPage), findsOneWidget);
      await tester.tap(find.byKey(ValueKey('work-${savedIds.last}')));
      await settle();
      await tester.pumpAndSettle();
      expect(find.byType(WorkReviewPage), findsOneWidget);
      await tester.tap(find.byTooltip('编辑照片'));
      await settle();
      expect(find.byType(PhotoEditorPage), findsOneWidget);
      await tester.tap(find.byTooltip('取消编辑'));
      await settle();
      expect(find.byType(WorkReviewPage), findsOneWidget);
      expect(find.textContaining('当前显示：原片'), findsOneWidget);
      expect(find.textContaining('${item.$3.round()}%'), findsOneWidget);
      await tester.tap(find.byTooltip('复制本次拍摄数据'));
      await settle();
      final json = jsonDecode(clipboard!) as Map;
      expect(json['requestId'], savedIds.last);
      expect(json['recipeId'], item.$2);
      expect(json['strength'], closeTo(item.$3 / 100, .00001));
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await settle();
      await tester.pumpAndSettle();
      expect(find.byType(WorkGalleryPage), findsOneWidget);
      tester.state<NavigatorState>(find.byType(Navigator).first).pop();
      await settle();
      await tester.pumpAndSettle();
      await settle();
      expect(find.text('强度 ${item.$3.round()}%'), findsOneWidget);
      expect(
          tester
              .widget<FloatingActionButton>(find.byType(FloatingActionButton))
              .onPressed,
          isNotNull);
      expect(nativeRecipe['strength'], closeTo(item.$3 / 100, .00001));
    }
    expect(savedIds.toSet(), hasLength(2));
    expect(starts, 3); // Cold start plus two returns, no manual lens switch.
    tester.binding.channelBuffers.push(
        'guangji/camera/events',
        const StandardMethodCodec().encodeSuccessEnvelope({
          'previewRecovered': true,
          'cameraRecovered': true,
          'previousSessionId': 'obsolete',
          'capabilities': {'sessionId': 'obsolete'},
        }),
        (_) {});
    tester.binding.channelBuffers.push(
        'guangji/camera/events',
        const StandardMethodCodec().encodeSuccessEnvelope({
          'previewRecovering': true,
          'sessionId': 'obsolete',
        }),
        (_) {});
    await settle();
    expect(
        tester
            .widget<FloatingActionButton>(find.byType(FloatingActionButton))
            .onPressed,
        isNotNull);
    tester
        .widget<Slider>(find.byKey(const ValueKey('filter-strength')))
        .onChanged!(55);
    await tester.tap(find.text('照片分析'));
    await settle();
    await tester.pumpAndSettle();
    expect(find.text('r2-analysis'), findsOneWidget);
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await settle();
    await tester.pumpAndSettle();
    await settle();
    expect(find.text('强度 55%'), findsOneWidget);
    expect(nativeRecipe['strength'], .55);
    expect(starts, 4);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(SystemChannels.platform, null);
    await drainStore(tester, store);
    root.deleteSync(recursive: true);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('filter taps and strength drag never focus the preview',
      (tester) async {
    granted = true;
    final root = Directory('D:/DevTemp').createTempSync('w031-panel-');
    final store = WorkStore(() async => root);
    final filters = FilterController(choices: [
      cameraFilters.first,
      const FilterChoice(
          'test-film', '测试胶片', true, {'id': 'test-film', 'strength': 0.65})
    ], apply: (v) async => ack(v));
    await tester.pumpWidget(MaterialApp(
        home: CameraPreviewPage(filterController: filters, workStore: store)));
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }
    await tester.tap(find.byTooltip('滤镜'));
    await tester.pump();
    await tester.tap(find.text('测试胶片'));
    await tester.pump();
    await tester.pump();
    expect(find.byKey(const ValueKey('filter-strength')), findsOneWidget);
    await tester.drag(
        find.byKey(const ValueKey('filter-strength')), const Offset(50, 0));
    await filters.flush();
    await tester.pump();
    expect(focusCalls, isEmpty);
    await tester.tap(find.byTooltip('滤镜'));
    await tester.pump();
    expect(find.byKey(const ValueKey('filter-strength')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    filters.dispose();
    await drainStore(tester, store);
    root.deleteSync(recursive: true);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('three aspect selections rebind the same preview content area',
      (tester) async {
    granted = true;
    await tester.pumpWidget(const MaterialApp(home: CameraPreviewPage()));
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }
    for (final ratio in ['4:3', '1:1', '16:9']) {
      final rect =
          tester.getRect(find.byKey(const ValueKey('preview-focus-surface')));
      final expected = ratio == '1:1'
          ? 1.0
          : ratio == '4:3'
              ? 4 / 3
              : 16 / 9;
      expect(rect.width / rect.height, closeTo(expected, 0.001));
      if (ratio != '16:9') {
        await tester.runAsync(() async {
          await tester.tap(find.text(ratio));
          await Future<void>.delayed(const Duration(milliseconds: 30));
        });
        for (var i = 0; i < 8; i++) {
          await tester.pump();
          await tester.runAsync(
              () => Future<void>.delayed(const Duration(milliseconds: 20)));
        }
      }
    }
    expect(starts, 3);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
      'rotation during capture preserves shutter context and queues rebind',
      (tester) async {
    granted = true;
    final root = Directory('D:/DevTemp').createTempSync('r1-rotation-');
    final store = WorkStore(() async => root);
    tester.view.physicalSize = const Size(400, 800);
    tester.view.devicePixelRatio = 1;
    addTearDown(tester.view.resetPhysicalSize);
    addTearDown(tester.view.resetDevicePixelRatio);
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.pumpWidget(MaterialApp(
        home: CameraPreviewPage(returnPhoto: false, workStore: store)));
    for (var i = 0; i < 5; i++) {
      await tester.pump();
    }
    final surface =
        tester.getRect(find.byKey(const ValueKey('preview-focus-surface')));
    await tester.tapAt(surface.center);
    await tester.pump();
    captureGate = Completer<Map<String, dynamic>>();
    await tester.tap(find.byTooltip('拍照'));
    await tester.pump();
    tester.view.physicalSize = const Size(800, 400);
    await tester.pump();
    await tester.runAsync(() async {
      captureGate!
          .complete({'path': File('test/fixtures/capture.jpg').absolute.path});
      await Future<void>.delayed(const Duration(milliseconds: 150));
    });
    for (var i = 0; i < 15; i++) {
      await tester.pump();
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
    }
    List<SavedWork>? saved;
    Object? loadError;
    await tester.runAsync(() async {
      unawaited(store.load().then((value) {
        saved = value;
      }, onError: (Object error, StackTrace _) {
        loadError = error;
      }));
    });
    for (var i = 0; i < 100 && saved == null && loadError == null; i++) {
      await tester.pump();
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
    }
    expect(loadError, isNull);
    expect(saved, isNotNull);
    final record = saved!.single;
    expect(record.metadata!['captureContext']['orientation'], 'portrait');
    expect(
        record.capturedAt,
        DateTime.parse(
            record.metadata!['captureContext']['createdAt'] as String));
    expect(record.metadata!['calibrationTaps'], hasLength(1));
    for (var i = 0; i < 100 && starts < 2; i++) {
      await tester.pump();
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 10)));
    }
    expect(starts, greaterThanOrEqualTo(2));
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await drainStore(tester, store);
    root.deleteSync(recursive: true);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('Android default opens camera', (tester) async {
    granted = true;
    await tester.pumpWidget(const PhotoGuideApp());
    await tester.pump();
    expect(find.byType(CameraPreviewPage), findsOneWidget);
    expect(
        tester
            .widget<CameraPreviewPage>(find.byType(CameraPreviewPage))
            .returnPhoto,
        isFalse);
    expect(find.text('照片分析'), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets('two captures stay on camera; analysis return restarts preview',
      (tester) async {
    granted = true;
    final root = Directory('D:/DevTemp').createTempSync('camera-home-');
    final store = WorkStore(() async => root);
    await tester.pumpWidget(MaterialApp(
        home: CameraPreviewPage(
            returnPhoto: false,
            workStore: store,
            analysisBuilder: (_) =>
                const Scaffold(body: Text('analysis-test')))));
    for (var i = 0; i < 4; i++) {
      await tester.pump();
    }
    await tester.tap(find.byTooltip('滤镜'));
    await tester.pump();
    expect(find.text('胶片'), findsOneWidget);
    for (final legacy in <Map<String, dynamic>>[
      {},
      {'score': null},
      {'score': 95},
    ]) {
      tester.binding.channelBuffers.push(
          'guangji/camera/events',
          const StandardMethodCodec().encodeSuccessEnvelope(
              {'type': 'frame', 'brightness': 118.0, ...legacy}),
          (_) {});
      await tester.pump();
    }
    for (var i = 0; i < 2; i++) {
      await tester.runAsync(() async {
        await tester.tap(find.byTooltip('拍照'));
        await Future<void>.delayed(const Duration(milliseconds: 200));
      });
      for (var wait = 0; wait < 20; wait++) {
        await tester.pump();
        await tester.runAsync(
            () => Future<void>.delayed(const Duration(milliseconds: 50)));
      }
      expect(find.byType(CameraPreviewPage), findsOneWidget);
      expect(
          tester
              .widget<FloatingActionButton>(find.byType(FloatingActionButton))
              .onPressed,
          isNotNull);
    }
    await tester.runAsync(() async {
      expect(await store.load(), hasLength(2));
    });
    await tester.runAsync(() async {
      await tester.tap(find.text('照片分析'));
      await Future<void>.delayed(const Duration(milliseconds: 100));
    });
    await tester.pump();
    await tester.pump();
    await tester.pump();
    await tester.pumpAndSettle();
    expect(find.text('analysis-test'), findsOneWidget);
    expect(stops, 1);
    tester.state<NavigatorState>(find.byType(Navigator).first).pop();
    await tester.pumpAndSettle();
    for (var wait = 0; wait < 5; wait++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    expect(starts, 2);
    expect(find.byType(AndroidView), findsOneWidget);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    await drainStore(tester, store);
    root.deleteSync(recursive: true);
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  Future<void> pumpPage(WidgetTester tester) async {
    await tester.pumpWidget(const MaterialApp(home: CameraPreviewPage()));
    await tester.pump();
    await tester.pump();
    await tester.pump();
  }

  testWidgets('focus is view-relative, latest tap wins, controls do not focus',
      (tester) async {
    granted = true;
    await pumpPage(tester);
    final rect =
        tester.getRect(find.byKey(const ValueKey('preview-focus-surface')));
    final first = rect.topLeft + Offset(rect.width * .3, rect.height * .65);
    final second = rect.topLeft + Offset(rect.width * .7, rect.height * .65);
    await tester.tapAt(first);
    await tester.pump();
    await tester.tapAt(second);
    await tester.pump();
    expect(focusCalls, hasLength(2));
    await tester.tap(find.byTooltip('曝光'));
    await tester.pump();
    expect(find.byType(Slider), findsOneWidget);
    await tester.tap(find.byTooltip('曝光'));
    await tester.pump();
    expect(find.byType(Slider), findsNothing);
    expect(focusCalls.last['focusX'], closeTo(.7, .001));
    expect(focusCalls.last['focusY'], closeTo(.65, .001));
    expect(tester.getCenter(find.byKey(const ValueKey('focus-selection'))).dx,
        closeTo(second.dx, .01));
    tester.binding.handleMetricsChanged();
    await tester.pump();
    expect(find.byKey(const ValueKey('focus-selection')), findsNothing);
    await tester
        .tapAt(rect.topLeft + Offset(rect.width * .5, rect.height * .25));
    await tester.pump();
    expect(focusCalls, hasLength(3));
    await tester.tap(find.byTooltip('滤镜'));
    await tester.pump();
    expect(find.text('胶片'), findsOneWidget);
    await tester.tap(find.byTooltip('滤镜'));
    await tester.pump();
    expect(find.text('胶片'), findsNothing);
    await tester.tap(find.byTooltip('无闪光灯'));
    await tester.tap(find.text('1.0×'));
    await tester.pump();
    await tester.drag(find.byType(Slider).first, const Offset(50, 0));
    await tester.pump();
    expect(focusCalls, hasLength(3));
    await tester.tap(find.byTooltip('曝光'));
    await tester.pump();
    expect(find.byType(Slider), findsOneWidget);
    await tester.tap(find.byTooltip('曝光'));
    await tester.pump();
    expect(find.byType(Slider), findsNothing);
    await tester.pump(const Duration(milliseconds: 1300));
    expect(find.byKey(const ValueKey('focus-selection')), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
      'denial recovers on settings resume, starts only after view creation',
      (tester) async {
    await pumpPage(tester);
    expect(find.text('打开应用设置'), findsOneWidget);
    expect(starts, 0);
    granted = true;
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.inactive);
    tester.binding.handleAppLifecycleStateChanged(AppLifecycleState.resumed);
    await tester.pump();
    await tester.pump();
    await tester.pump();
    for (var i = 0; i < 5; i++) {
      await tester.pump();
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 20)));
    }
    expect(find.byType(AndroidView), findsOneWidget);
    expect(starts, 1);
    expect(find.textContaining('已就绪'), findsNothing);
    expect(
        tester
            .widget<FloatingActionButton>(find.byType(FloatingActionButton))
            .onPressed,
        isNotNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));

  testWidgets(
      'failed start retries and leaving cancels session/subscription before reentry',
      (tester) async {
    granted = true;
    failStart = true;
    await pumpPage(tester);
    expect(find.text('重试启动相机'), findsOneWidget);
    expect(starts, 1);
    failStart = false;
    await tester.tap(find.text('重试启动相机'));
    await tester.pump();
    await tester.pump();
    for (var wait = 0; wait < 5; wait++) {
      await tester.runAsync(
          () => Future<void>.delayed(const Duration(milliseconds: 50)));
      await tester.pump();
    }
    expect(starts, 2);
    expect(
        listens, 1); // The failed start and its retry share one subscription.
    expect(find.textContaining('已就绪'), findsNothing);
    expect(
        tester
            .widget<FloatingActionButton>(find.byType(FloatingActionButton))
            .onPressed,
        isNotNull);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
    expect(stops, 1);
    expect(cancels, 1);
    await pumpPage(tester);
    expect(starts, 3);
    expect(listens, 2);
    expect(find.text('重试启动相机'), findsNothing);
    await tester.pumpWidget(const SizedBox());
    await tester.pump();
  }, variant: TargetPlatformVariant.only(TargetPlatform.android));
}
