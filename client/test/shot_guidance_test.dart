import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_app/camera/shot_guidance.dart';

const _near = ShotGuidance(
  id: 'near',
  action: '靠近一点',
  reason: '人物在画面中偏小',
  explanation: '适当靠近可以突出人物，减少周围杂乱背景。',
);
const _back = ShotGuidance(
  id: 'back',
  action: '退后一点',
  reason: '人物脚部快要出画了',
  explanation: '退后可以让人物完整入镜。',
);

Widget _host({
  ShotGuidance? guidance,
  bool enabled = true,
  bool visible = true,
  double textScale = 1,
  EdgeInsets safeInsets = EdgeInsets.zero,
  VoidCallback? onPreviewTap,
  VoidCallback? onShutterTap,
}) =>
    MaterialApp(
      home: Scaffold(
        body: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context).copyWith(
              textScaler: TextScaler.linear(textScale),
              padding: safeInsets,
            ),
            child: SafeArea(
              child: Stack(
                fit: StackFit.expand,
                children: [
                  GestureDetector(
                    behavior: HitTestBehavior.opaque,
                    onTap: onPreviewTap,
                    child: const SizedBox.expand(),
                  ),
                  if (onShutterTap != null)
                    Positioned(
                      left: 0,
                      right: 0,
                      bottom: 32,
                      child: Center(
                        child: FloatingActionButton.large(
                          tooltip: '测试快门',
                          onPressed: onShutterTap,
                          child: const Icon(Icons.camera_alt),
                        ),
                      ),
                    ),
                  ShotGuidanceOverlay(
                    guidance: guidance,
                    enabled: enabled,
                    visible: visible,
                  ),
                ],
              ),
            ),
          ),
        ),
      ),
    );

void main() {
  final close = find.byTooltip('关闭拍摄引导');

  testWidgets(
      'absent, invalid, disabled, and withdrawn steps leave no UI or hit area',
      (tester) async {
    var previewTaps = 0;
    Widget host(ShotGuidance? step, {bool enabled = true}) => _host(
        guidance: step, enabled: enabled, onPreviewTap: () => previewTaps++);
    await tester.pumpWidget(host(_near));
    final previousCloseCenter = tester.getCenter(close);
    for (final state in [
      host(null),
      host(const ShotGuidance(id: 'invalid', action: ' ', reason: '依据')),
      host(_near, enabled: false),
    ]) {
      await tester.pumpWidget(state);
      expect(close, findsNothing);
      expect(find.text(_near.action), findsNothing);
      expect(find.byType(TextButton), findsNothing);
      await tester.tapAt(previousCloseCenter);
    }
    expect(previewTaps, 3);
  });

  testWidgets(
      'default state has no prompt, a supplied step has only one action and reason',
      (tester) async {
    await tester.pumpWidget(_host());
    expect(close, findsNothing);
    expect(find.byType(TextButton), findsNothing);
    await tester.pumpWidget(_host(guidance: _near));
    expect(find.text(_near.action), findsOneWidget);
    expect(find.text(_near.reason), findsOneWidget);
    expect(find.text(_back.action), findsNothing);
    final action = tester.getRect(find.text(_near.action));
    expect(tester.getTopLeft(find.text(_near.reason)).dy,
        greaterThan(action.bottom));
    expect(find.text(_near.explanation!), findsNothing);
  });

  testWidgets(
      'explanation toggles, survives an ordinary rebuild and resets on a new step',
      (tester) async {
    await tester.pumpWidget(_host(guidance: _near));
    await tester.tap(find.text(_near.reason));
    await tester.pump();
    expect(find.text(_near.explanation!), findsOneWidget);
    await tester.pumpWidget(_host(
        guidance: ShotGuidance(
      id: _near.id,
      action: _near.action,
      reason: _near.reason,
      explanation: _near.explanation,
    )));
    expect(find.text(_near.explanation!), findsOneWidget);
    await tester.tap(find.text(_near.reason));
    await tester.pump();
    expect(find.text(_near.explanation!), findsNothing);
    await tester.tap(find.text(_near.reason));
    await tester.pump();
    await tester.pumpWidget(_host(guidance: _back));
    expect(find.text(_near.action), findsNothing);
    expect(find.text(_near.reason), findsNothing);
    expect(find.text(_near.explanation!), findsNothing);
    expect(find.text(_back.action), findsOneWidget);
    expect(find.text(_back.reason), findsOneWidget);
    expect(find.text(_back.explanation!), findsNothing);
  });

  testWidgets('an undismissed step returns after temporary hiding',
      (tester) async {
    await tester.pumpWidget(_host(guidance: _near));
    expect(close.hitTestable(), findsOneWidget);
    await tester.pumpWidget(_host(guidance: _near, visible: false));
    expect(close, findsNothing);
    await tester.pumpWidget(_host(guidance: _near));
    expect(close.hitTestable(), findsOneWidget);
    expect(find.text(_near.reason).hitTestable(), findsOneWidget);
  });

  testWidgets(
      'dismissal lasts across new steps and transient hiding until reenabled',
      (tester) async {
    await tester.pumpWidget(_host(guidance: _near));
    await tester.tap(find.text(_near.reason));
    await tester.pump();
    await tester.tap(close);
    await tester.pump();
    expect(find.text(_near.action), findsNothing);
    expect(find.text(_near.reason), findsNothing);
    expect(find.text(_near.explanation!), findsNothing);
    expect(close, findsNothing);
    await tester.pumpWidget(_host(guidance: _near, visible: false));
    await tester.pumpWidget(_host(guidance: _near));
    expect(close, findsNothing);
    await tester.pumpWidget(_host(guidance: _back, visible: false));
    await tester.pumpWidget(_host(guidance: _back));
    expect(close, findsNothing);
    await tester.pumpWidget(_host(guidance: _back, enabled: false));
    await tester.pumpWidget(_host(guidance: _back, enabled: true));
    expect(find.text(_back.action), findsOneWidget);
    expect(find.text(_back.explanation!), findsNothing);
  });

  testWidgets('passive text and outside taps reach the preview',
      (tester) async {
    var taps = 0;
    final step = ShotGuidance(
        id: 'plain',
        action: _near.action,
        reason: _near.reason,
        explanation: ' ');
    await tester.pumpWidget(_host(guidance: step, onPreviewTap: () => taps++));
    expect(find.byType(TextButton), findsNothing);
    expect(find.byIcon(Icons.expand_more), findsNothing);
    await tester.tapAt(tester.getCenter(find.text(step.action)));
    await tester.tapAt(tester.getCenter(find.text(step.reason)));
    await tester.tapAt(const Offset(12, 120));
    expect(taps, 3);
    await tester.tap(close);
    await tester.pump();
    expect(taps, 3);
  });

  for (final (size, scale, insets, compact) in [
    (const Size(390, 844), 1.0, const EdgeInsets.fromLTRB(0, 30, 0, 24), false),
    (const Size(320, 568), 2.5, const EdgeInsets.fromLTRB(0, 24, 0, 20), false),
    (const Size(640, 360), 1.0, EdgeInsets.zero, true),
    (
      const Size(640, 360),
      1.5,
      const EdgeInsets.fromLTRB(24, 12, 16, 16),
      true
    ),
    (const Size(520, 232), 1.0, EdgeInsets.zero, true),
  ]) {
    testWidgets('camera placement at $size, text ×$scale and insets $insets',
        (tester) async {
      addTearDown(() => tester.binding.setSurfaceSize(null));
      await tester.binding.setSurfaceSize(size);
      var focusTaps = 0;
      var shutterTaps = 0;
      await tester.pumpWidget(_host(
        guidance: _near,
        textScale: scale,
        safeInsets: insets,
        onPreviewTap: () => focusTaps++,
        onShutterTap: () => shutterTaps++,
      ));
      expect(tester.takeException(), isNull);
      final shutter = find.byTooltip('测试快门');
      final action = find.text(_near.action);
      final reason = find.text(_near.reason);
      final explanation = find.text(_near.explanation!);
      final viewport = find.byType(SingleChildScrollView);
      final actionRect = tester.getRect(action);
      final reasonRect = tester.getRect(reason);
      final viewportRect = tester.getRect(viewport);
      final closeRect = tester.getRect(close);
      final shutterRect = tester.getRect(shutter);
      expect(closeRect.size, const Size.square(48));
      expect(viewportRect.top, insets.top + (compact ? 56 : 60));
      expect(actionRect.top, greaterThanOrEqualTo(viewportRect.top));
      expect(reasonRect.top, greaterThanOrEqualTo(actionRect.bottom));
      expect(reasonRect.bottom, lessThanOrEqualTo(viewportRect.bottom));
      expect(closeRect.overlaps(shutterRect), isFalse);
      expect(viewportRect.overlaps(shutterRect), isFalse);
      if (compact) {
        expect(closeRect.right, lessThan(shutterRect.left));
        expect(
            closeRect.right,
            lessThanOrEqualTo(
                (size.width + insets.left - insets.right) / 2 - 112));
      } else {
        expect(
            (viewportRect.left + closeRect.right) / 2, shutterRect.center.dx);
      }
      await tester.tapAt(actionRect.center);
      await tester.tapAt(Offset(insets.left + 4, viewportRect.top + 10));
      expect(focusTaps, 2);
      await tester.tap(shutter.hitTestable());
      expect(shutterTaps, 1);
      await tester.tap(reason.hitTestable());
      await tester.pump();
      await tester.ensureVisible(explanation);
      await tester.pump();
      final expandedViewport = tester.getRect(viewport);
      expect(tester.getRect(explanation).top,
          greaterThanOrEqualTo(expandedViewport.top - 0.01));
      await Scrollable.ensureVisible(tester.element(explanation), alignment: 1);
      await tester.pump();
      expect(tester.getRect(explanation).bottom,
          lessThanOrEqualTo(expandedViewport.bottom + 0.01));
      expect(expandedViewport.overlaps(shutterRect), isFalse);
      expect(close.hitTestable(), findsOneWidget);
      await tester.ensureVisible(reason);
      await tester.pump();
      await tester.tap(reason.hitTestable());
      await tester.pump();
      expect(explanation, findsNothing);
      expect(tester.takeException(), isNull);
      await tester.tap(close.hitTestable());
      await tester.pump();
      expect(close, findsNothing);
      await tester.tapAt(closeRect.center);
      expect(focusTaps, 3);
    });
  }

  testWidgets('hides when scaled text cannot fit without covering controls',
      (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final size in [const Size(240, 360), const Size(520, 232)]) {
      await tester.binding.setSurfaceSize(size);
      var shutterTaps = 0;
      await tester.pumpWidget(_host(
        guidance: _near,
        textScale: 2.5,
        safeInsets: const EdgeInsets.fromLTRB(16, 12, 16, 12),
        onShutterTap: () => shutterTaps++,
      ));
      expect(find.text(_near.action), findsNothing);
      expect(close, findsNothing);
      await tester.tap(find.byTooltip('测试快门').hitTestable());
      expect(shutterTaps, 1);
      expect(tester.takeException(), isNull);
    }
  });
}
