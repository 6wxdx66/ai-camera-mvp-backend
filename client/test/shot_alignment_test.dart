import 'package:flutter/rendering.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:photo_app/camera/shot_alignment.dart';
import 'package:photo_app/camera/shot_alignment_decision.dart';
import 'package:photo_app/camera/shot_alignment_tracker.dart';
import 'package:photo_app/camera/shot_guidance.dart';

const _preview = Rect.fromLTWH(60, 100, 300, 400);
const _step = ShotAlignment(
    state: ShotAlignmentState.aligning,
    subject: Offset(.25, .66),
    target: Offset(.70, .45));
const _aligned = ShotAlignment(
    state: ShotAlignmentState.aligned,
    subject: Offset(.68, .46),
    target: Offset(.70, .45));
const _distance =
    ShotGuidance(id: 'distance', action: '靠近一点', reason: '人物在画面中偏小');

Widget _host({
  ShotAlignment? alignment,
  Rect? preview = _preview,
  ShotGuidance? distance,
  bool enabled = true,
  bool visible = true,
  double fontScale = 1,
  Color background = const Color(0xFF12181A),
  VoidCallback? onTap,
  VoidCallback? onScale,
  VoidCallback? onShutter,
}) =>
    MaterialApp(
      home: Scaffold(
        backgroundColor: background,
        body: Builder(
          builder: (context) => MediaQuery(
            data: MediaQuery.of(context)
                .copyWith(textScaler: TextScaler.linear(fontScale)),
            child: Stack(
              fit: StackFit.expand,
              children: [
                GestureDetector(
                  behavior: HitTestBehavior.opaque,
                  onTap: onTap,
                  onScaleUpdate: onScale == null ? null : (_) => onScale(),
                  child: const SizedBox.expand(),
                ),
                if (onShutter != null)
                  Align(
                    alignment: Alignment.bottomCenter,
                    child: FloatingActionButton(
                      tooltip: '测试快门',
                      onPressed: onShutter,
                      child: const Icon(Icons.camera_alt),
                    ),
                  ),
                ShotGuidanceOverlay(
                  enabled: enabled,
                  visible: visible,
                  alignment: alignment,
                  visiblePreview: preview,
                  guidance: distance,
                ),
              ],
            ),
          ),
        ),
      ),
    );

final _paint = find.byWidgetPredicate((widget) =>
    widget is CustomPaint && widget.painter is ShotAlignmentPainter);
final _close = find.byTooltip('关闭拍摄引导');

ShotAlignmentGeometry _drawing(WidgetTester tester) =>
    (tester.widget<CustomPaint>(_paint).painter! as ShotAlignmentPainter)
        .geometry;

void main() {
  testWidgets(
      'decisions drive the existing overlay without reopening dismissal',
      (tester) async {
    // Synthetic candidate thresholds only.
    final thresholds = ShotAlignmentThresholds(enterRatio: .04, exitRatio: .07);
    var previous = ShotAlignmentState.hidden;
    Future<void> render(Offset subject,
        {Offset target = const Offset(.6, .5),
        bool evidence = true,
        bool reset = false}) async {
      final result = decideShotAlignment(
          subject: subject,
          target: target,
          visiblePreview: _preview,
          evidenceValid: evidence,
          previousState: previous,
          thresholds: thresholds,
          resetHistory: reset);
      previous = result.state;
      await tester.pumpWidget(_host(
          distance: _distance,
          alignment: ShotAlignment(
              state: result.state, subject: subject, target: target)));
      expect(find.text(_distance.action), findsNothing);
    }

    void checkAligned() {
      expect(find.text('已对齐'), findsOneWidget);
      expect(find.text('人物位置合适'), findsOneWidget);
      expect(_drawing(tester).arrow, isNull);
      expect(_paint, paintsExactlyCountTimes(#drawCircle, 2));
      expect(_paint, paintsExactlyCountTimes(#drawPath, 2));
    }

    await render(const Offset(.25, .5));
    expect(find.text('对准目标圆'), findsOneWidget);
    expect(find.text('让白点进入圆环'), findsOneWidget);
    expect(_drawing(tester).arrow, isNotNull);
    expect(_paint, paintsExactlyCountTimes(#drawCircle, 4));
    await render(const Offset(.57, .5));
    checkAligned();
    await render(const Offset(.545, .5));
    checkAligned();
    await render(const Offset(.52, .5));
    expect(find.text('对准目标圆'), findsOneWidget);
    expect(_paint, paintsExactlyCountTimes(#drawCircle, 4));
    await render(const Offset(.57, .5));
    checkAligned();
    await render(const Offset(.57, .5), evidence: false);
    expect(_paint, findsNothing);
    expect(_close, findsNothing);
    await render(const Offset(.55, .5));
    expect(find.text('对准目标圆'), findsOneWidget);
    await render(const Offset(.57, .5));
    checkAligned();
    await render(const Offset(.57, .5),
        target: const Offset(.625, .5), reset: true);
    expect(find.text('对准目标圆'), findsOneWidget);
    await tester.tap(_close.hitTestable());
    await tester.pump();
    await render(const Offset(.6, .5));
    expect(previous, ShotAlignmentState.aligned);
    expect(_paint, findsNothing);
    expect(_close, findsNothing);
    expect(find.text('已对齐'), findsNothing);
  });

  testWidgets('stable observations drive dual-circle feedback and dismissal',
      (tester) async {
    // All timings and thresholds here are synthetic test inputs.
    final tracker = ShotAlignmentTracker(ShotAlignmentStability(
      thresholds: ShotAlignmentThresholds(enterRatio: .04, exitRatio: .07),
      requiredObservations: 3,
      maxObservationGap: const Duration(milliseconds: 350),
    ));
    final scope = tracker.beginScope(
        sessionId: 'test', targetId: 'subject', geometryId: 1);
    const target = Offset(.5, .5);
    var frame = 0;

    Future<ShotAlignmentState> render(double dx, {bool evidence = true}) async {
      final now = Duration(milliseconds: ++frame * 20);
      final result = tracker.observe(
        ShotAlignmentObservation(
          scope: scope,
          frameId: frame,
          subject: evidence ? target + Offset(dx, 0) : null,
          target: target,
          visiblePreview: _preview,
          evidenceValid: evidence,
          receivedAt: now,
          deadline: now + const Duration(milliseconds: 250),
        ),
        now: now,
      );
      await tester.pumpWidget(_host(
        distance: _distance,
        alignment: ShotAlignment(
          state: result.state,
          subject: result.observation?.subject,
          target: result.observation?.target,
        ),
      ));
      expect(find.text(_distance.action), findsNothing);
      return result.state;
    }

    void expectWhite() {
      expect(find.text('对准目标圆'), findsOneWidget);
      expect(find.text('让白点进入圆环'), findsOneWidget);
      expect(find.text('已对齐'), findsNothing);
      expect(_drawing(tester).aligned, isFalse);
      expect(_paint, paintsExactlyCountTimes(#drawCircle, 4));
    }

    void expectGreen() {
      expect(find.text('已对齐'), findsOneWidget);
      expect(find.text('人物位置合适'), findsOneWidget);
      expect(_drawing(tester).arrow, isNull);
      expect(_paint, paintsExactlyCountTimes(#drawCircle, 2));
      expect(_paint, paintsExactlyCountTimes(#drawPath, 2));
      expect(
          _paint,
          paints
            ..circle()
            ..circle(
                color: const Color(0xFF81F0BD), style: PaintingStyle.stroke)
            ..path()
            ..path(color: const Color(0xFF81F0BD)));
    }

    for (final dx in [.2, .03, .2, .03, .02]) {
      expect(await render(dx), ShotAlignmentState.aligning);
      expectWhite();
      if (dx == .2) expect(_drawing(tester).arrow, isNotNull);
    }
    expect(await render(.03), ShotAlignmentState.aligned);
    expectGreen();
    expect(await render(.055), ShotAlignmentState.aligned);
    expectGreen();
    expect(await render(.08), ShotAlignmentState.aligning);
    expectWhite();

    // Reestablish the check so withdrawal is tested from the confirmed state.
    await render(.03);
    await render(.02);
    await render(.03);
    expectGreen();
    expect(await render(0, evidence: false), ShotAlignmentState.hidden);
    expect(_paint, findsNothing);
    expect(_close, findsNothing);
    expect(find.text('已对齐'), findsNothing);
    expect(find.text('对准目标圆'), findsNothing);
    expect(find.text('人物位置合适'), findsNothing);

    await render(.03);
    expectWhite();
    await render(.02);
    expectWhite();
    expect(await render(.03), ShotAlignmentState.aligned);
    expectGreen();
    await tester.tap(_close.hitTestable());
    await tester.pump();
    expect(_paint, findsNothing);
    expect(_close, findsNothing);
    expect(find.text('已对齐'), findsNothing);

    await render(.2);
    await render(.03);
    await render(.02);
    expect(await render(.03), ShotAlignmentState.aligned);
    expect(_paint, findsNothing);
    expect(_close, findsNothing);
    expect(find.text('已对齐'), findsNothing);
  });

  test('arrows point in all directions and stop outside the dot and ring', () {
    for (final target in [
      const Offset(.2, .5),
      const Offset(.8, .5),
      const Offset(.5, .2),
      const Offset(.5, .8),
      const Offset(.2, .2),
      const Offset(.8, .8),
      const Offset(.2, .8),
      const Offset(.8, .2),
    ]) {
      final g = ShotAlignmentGeometry.resolve(
        ShotAlignment(
            state: ShotAlignmentState.aligning,
            subject: const Offset(.5, .5),
            target: target),
        _preview,
        const Size(450, 600),
      )!;
      final arrow = g.arrow!;
      final delta = g.target - g.subject;
      final direction = delta / delta.distance;
      final shaft = arrow.tip - arrow.start;
      expect((shaft / shaft.distance - direction).distance, closeTo(0, 1e-9));
      expect(
          (arrow.start - g.subject).distance, closeTo(g.dotRadius + 5, 1e-9));
      expect((g.target - arrow.tip).distance, closeTo(g.ringRadius + 5, 1e-9));
      final headCenter = (arrow.left + arrow.right) / 2;
      expect(
          (arrow.tip - headCenter - direction * 8).distance, closeTo(0, 1e-9));
      expect((arrow.left - arrow.right).distance, closeTo(8, 1e-9));
    }
  });

  test('coincident and short gaps never yield an arrow', () {
    for (final subject in [const Offset(.5, .5), const Offset(.53, .48)]) {
      final g = ShotAlignmentGeometry.resolve(
        ShotAlignment(
            state: ShotAlignmentState.aligning,
            subject: subject,
            target: const Offset(.5, .5)),
        _preview,
        const Size(450, 600),
      )!;
      expect(g.arrow, isNull);
      expect(g.aligned, isFalse);
    }
  });

  testWidgets('painting positions update for both subject and target',
      (tester) async {
    await tester.pumpWidget(_host(alignment: _step));
    final initial = _drawing(tester);
    expect(initial.subject, const Offset(135, 364));
    expect(initial.target, const Offset(270, 280));
    expect(initial.dotRadius, lessThan(initial.ringRadius));
    expect(initial.arrow, isNotNull);
    expect(
        _paint,
        paints
          ..circle(
              x: initial.target.dx,
              y: initial.target.dy,
              radius: initial.ringRadius)
          ..circle(
              x: initial.target.dx,
              y: initial.target.dy,
              radius: initial.ringRadius)
          ..circle(
              x: initial.subject.dx,
              y: initial.subject.dy,
              radius: initial.dotRadius + 1)
          ..circle(
              x: initial.subject.dx,
              y: initial.subject.dy,
              radius: initial.dotRadius));
    await tester.pumpWidget(_host(
        alignment: const ShotAlignment(
            state: ShotAlignmentState.aligning,
            subject: Offset(.4, .4),
            target: Offset(.8, .5))));
    final moved = _drawing(tester);
    expect(moved.subject, const Offset(180, 260));
    expect(moved.target, const Offset(300, 300));
    expect(
        ShotAlignmentPainter(moved)
            .shouldRepaint(ShotAlignmentPainter(initial)),
        isTrue);
  });

  testWidgets('alignment and distance share one banner and aligned has a check',
      (tester) async {
    await tester.pumpWidget(_host(alignment: _step, distance: _distance));
    expect(find.text('对准目标圆'), findsOneWidget);
    expect(find.text('让白点进入圆环'), findsOneWidget);
    expect(find.text(_distance.action), findsNothing);
    await tester.pumpWidget(_host(alignment: _aligned, distance: _distance));
    final aligned = _drawing(tester);
    expect(aligned.aligned, isTrue);
    expect(aligned.arrow, isNull);
    expect(aligned.target, const Offset(270, 280));
    expect(aligned.subject, isNot(aligned.target));
    expect(
        _paint,
        paints
          ..circle(
              x: aligned.target.dx,
              y: aligned.target.dy,
              radius: aligned.ringRadius)
          ..circle(color: const Color(0xFF81F0BD), style: PaintingStyle.stroke)
          ..path()
          ..path(color: const Color(0xFF81F0BD)));
    expect(_paint, paintsExactlyCountTimes(#drawCircle, 2));
    expect(_paint, paintsExactlyCountTimes(#drawPath, 2));
    expect(find.text('已对齐'), findsOneWidget);
    expect(find.text('人物位置合适'), findsOneWidget);
    await tester.pumpWidget(_host(alignment: _step, distance: _distance));
    expect(find.text('已对齐'), findsNothing);
    expect(_drawing(tester).arrow, isNotNull);
    expect(_paint, paintsExactlyCountTimes(#drawCircle, 4));
    await tester.pumpWidget(_host(distance: _distance));
    expect(_paint, findsNothing);
    expect(find.text(_distance.action), findsOneWidget);
  });

  testWidgets(
      'invalid, disabled, hidden and withdrawn data remove every element',
      (tester) async {
    await tester.pumpWidget(_host(alignment: _step));
    expect(_paint, findsOneWidget);
    for (final host in [
      _host(),
      _host(alignment: _step, enabled: false),
      _host(alignment: const ShotAlignment(state: ShotAlignmentState.hidden)),
      _host(alignment: const ShotAlignment(state: ShotAlignmentState.aligning)),
      _host(alignment: _step, preview: null),
      _host(alignment: _step, preview: Rect.zero),
      _host(
          alignment: _step,
          preview: const Rect.fromLTRB(0, 0, double.infinity, 20)),
      _host(alignment: _step, preview: const Rect.fromLTWH(-1, 0, 20, 20)),
      for (final point in [
        const Offset(-.01, .5),
        const Offset(.5, 1.01),
        const Offset(double.nan, .5),
        const Offset(.5, double.infinity),
      ])
        _host(
            alignment: ShotAlignment(
                state: ShotAlignmentState.aligning,
                subject: point,
                target: const Offset(.5, .5))),
    ]) {
      await tester.pumpWidget(host);
      expect(_paint, findsNothing);
      expect(_close, findsNothing);
      expect(find.text('对准目标圆'), findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets(
      'dismissal survives updates and hides distance too until re-enabled',
      (tester) async {
    await tester.pumpWidget(_host(alignment: _step));
    await tester.pumpWidget(_host(alignment: _step, visible: false));
    expect(_paint, findsNothing);
    await tester.pumpWidget(_host(alignment: _step));
    expect(_paint, findsOneWidget);
    await tester.tap(_close.hitTestable());
    await tester.pump();
    for (final host in [
      _host(alignment: _aligned),
      _host(alignment: _step, visible: false),
      _host(alignment: _step),
      _host(distance: _distance),
    ]) {
      await tester.pumpWidget(host);
      expect(_paint, findsNothing);
      expect(_close, findsNothing);
      expect(find.text('已对齐'), findsNothing);
      expect(find.text(_distance.action), findsNothing);
    }
    await tester.pumpWidget(_host(alignment: _aligned, enabled: false));
    await tester.pumpWidget(_host(alignment: _aligned));
    expect(_paint, findsOneWidget);
    expect(_close.hitTestable(), findsOneWidget);
  });

  testWidgets('drawing leaves taps, pinch gestures and shutter reachable',
      (tester) async {
    var taps = 0, scales = 0, shutters = 0;
    await tester.pumpWidget(_host(
        alignment: _step,
        onTap: () => taps++,
        onScale: () => scales++,
        onShutter: () => shutters++));
    final geometry = _drawing(tester);
    await tester.tapAt(geometry.subject);
    expect(taps, 1);
    final a = await tester.startGesture(geometry.subject, pointer: 1);
    final b = await tester.startGesture(geometry.target, pointer: 2);
    await a.moveBy(const Offset(-40, 0));
    await b.moveBy(const Offset(40, 0));
    await a.up();
    await b.up();
    expect(scales, greaterThan(0));
    await tester.tap(find.byTooltip('测试快门').hitTestable());
    expect(shutters, 1);
  });

  testWidgets(
      'portrait and landscape use the actual offset, even with large text',
      (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    for (final (size, preview, fontScale) in [
      (const Size(320, 568), const Rect.fromLTWH(20, 50, 280, 430), 2.0),
      (const Size(640, 360), const Rect.fromLTWH(50, 28, 520, 280), 1.5),
      (const Size(430, 550), const Rect.fromLTWH(55, 70, 320, 320), 1.0),
    ]) {
      await tester.binding.setSurfaceSize(size);
      await tester.pumpWidget(
          _host(alignment: _aligned, preview: preview, fontScale: fontScale));
      final g = _drawing(tester);
      expect(g.target.dx, closeTo(preview.left + preview.width * .7, 1e-9));
      expect(g.target.dy, closeTo(preview.top + preview.height * .45, 1e-9));
      expect(g.subject.dx, closeTo(preview.left + preview.width * .68, 1e-9));
      expect(g.subject.dy, closeTo(preview.top + preview.height * .46, 1e-9));
      expect(_close.hitTestable(), findsOneWidget);
      expect(tester.takeException(), isNull);
    }
  });

  testWidgets('320-wide default text fits one line with an actionable close',
      (tester) async {
    addTearDown(() => tester.binding.setSurfaceSize(null));
    await tester.binding.setSurfaceSize(const Size(320, 568));
    await tester.pumpWidget(_host(
        alignment: _step, preview: const Rect.fromLTWH(15, 38, 290, 438)));
    for (final copy in ['对准目标圆', '让白点进入圆环']) {
      final paragraph = tester.renderObject<RenderParagraph>(find.text(copy));
      final boxes = paragraph.getBoxesForSelection(
          TextSelection(baseOffset: 0, extentOffset: copy.length));
      expect(boxes, isNotEmpty);
      expect(boxes.map((box) => box.top).toSet(), hasLength(1));
      expect(tester.getRect(find.text(copy)).overlaps(tester.getRect(_close)),
          isFalse);
    }
    expect(_close.hitTestable(), findsOneWidget);
  });

  testWidgets(
      'edge clipping keeps centers and the banner can avoid a high target',
      (tester) async {
    for (final background in [Colors.white, Colors.black]) {
      await tester.pumpWidget(_host(
        background: background,
        alignment: const ShotAlignment(
            state: ShotAlignmentState.aligning,
            subject: Offset(0, 1),
            target: Offset(.98, .01)),
      ));
      final edge = _drawing(tester);
      expect(edge.subject, _preview.bottomLeft);
      expect(edge.target, const Offset(354, 104));
      expect(
          _paint,
          paints
            ..clipRect(rect: _preview)
            ..circle(x: edge.target.dx, y: edge.target.dy, strokeWidth: 4.5)
            ..circle(color: const Color(0xFFFAFAFA)));
      expect(tester.takeException(), isNull);
    }
    const topPreview = Rect.fromLTWH(100, 40, 600, 500);
    await tester.pumpWidget(_host(
        preview: topPreview,
        alignment: const ShotAlignment(
            state: ShotAlignmentState.aligning,
            subject: Offset(.3, .5),
            target: Offset(.5, .10))));
    final high = _drawing(tester);
    expect(high.target, const Offset(400, 90));
    expect(tester.getRect(find.text('对准目标圆')).top,
        greaterThan(high.target.dy + high.ringRadius));
    expect(_close.hitTestable(), findsOneWidget);
  });

  testWidgets('target may overlap the shutter without changing its hit region',
      (tester) async {
    var shots = 0;
    const preview = Rect.fromLTWH(0, 0, 800, 600);
    final shutter = find.byTooltip('测试快门');
    await tester.pumpWidget(_host(onShutter: () => shots++, preview: preview));
    final center = tester.getCenter(shutter);
    await tester.pumpWidget(_host(
        onShutter: () => shots++,
        preview: preview,
        alignment: ShotAlignment(
            state: ShotAlignmentState.aligning,
            subject: const Offset(.25, .5),
            target: Offset(
                center.dx / preview.width, center.dy / preview.height))));
    expect((_drawing(tester).target - center).distance, closeTo(0, 1e-9));
    await tester.tap(shutter.hitTestable());
    expect(shots, 1);
  });
}
