import 'dart:ui' as ui;

import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_app/camera/pose_reference_overlay.dart';
import 'package:photo_app/camera/pose_reference_template.dart';

const _front = PoseReferenceTemplate.relaxedFront;
const _side = PoseReferenceTemplate.softTurn;
const _surface = Size(800, 600);
const _preview = Rect.fromLTWH(80, 30, 650, 510);
const _placement = Rect.fromLTWH(120, 60, 210, 420);

PoseReferenceGeometry _geometry({
  Size surface = _surface,
  Rect preview = _preview,
  Rect placement = _placement,
  bool mirror = false,
}) =>
    PoseReferenceGeometry.resolve(
      surface: surface,
      visiblePreview: preview,
      placement: placement,
      mirror: mirror,
    )!;

final _paint = find.byWidgetPredicate((widget) =>
    widget is CustomPaint && widget.painter is PoseReferencePainter);

PoseReferencePainter _painter(WidgetTester tester) =>
    tester.widget<CustomPaint>(_paint).painter! as PoseReferencePainter;

Widget _host(Widget overlay, {VoidCallback? onTap, VoidCallback? onScale}) =>
    Directionality(
      textDirection: TextDirection.ltr,
      child: Stack(fit: StackFit.expand, children: [
        GestureDetector(
          behavior: HitTestBehavior.opaque,
          onTap: onTap,
          onScaleUpdate: onScale == null ? null : (_) => onScale(),
        ),
        overlay,
      ]),
    );

void main() {
  test('independent original contours and plausible finite design anchors', () {
    const design = PoseReferenceTemplate.designSize;
    final bounds = Offset.zero & design;
    expect(_front.id, 'reference_relaxed_front');
    expect(_side.id, 'reference_soft_turn');
    expect(_front.name, '自然站姿');
    expect(_side.name, '轻侧身');
    for (final template in PoseReferenceTemplate.values) {
      final outline = template.createOutline();
      final a = template.anchors;
      final outlineBounds = outline.getBounds();
      expect(outlineBounds.isFinite, isTrue);
      expect(bounds.contains(outlineBounds.topLeft), isTrue);
      expect(bounds.contains(outlineBounds.bottomRight), isTrue);
      expect(outlineBounds.height, inInclusiveRange(700, 730));
      final anchors = [
        a.head,
        a.rightShoulder,
        a.leftShoulder,
        a.hips,
        a.rightAnkle,
        a.leftAnkle,
      ];
      for (final anchor in anchors) {
        expect(anchor.isFinite, isTrue);
        expect(outline.contains(anchor), isTrue,
            reason: '${template.id} $anchor');
      }
      expect(a.rightShoulder.dx, lessThan(a.hips.dx));
      expect(a.leftShoulder.dx, greaterThan(a.hips.dx));
      expect(a.head.dy, lessThan(a.rightShoulder.dy));
      expect(a.leftShoulder.dy, lessThan(a.hips.dy));
      expect(a.hips.dy, lessThan(a.rightAnkle.dy));
      expect(a.hips.dy, lessThan(a.leftAnkle.dy));
      expect(a.rightAnkle.dx, lessThan(a.leftAnkle.dx));
      expect(a.rightAnkle.dy, lessThan(a.floorY));
      expect(a.leftAnkle.dy, lessThan(a.floorY));
      expect(a.floorY, closeTo(outlineBounds.bottom, 2));
      expect(outline.computeMetrics().first.isClosed, isTrue);
    }
    final frontOutline = _front.createOutline();
    final sideOutline = _side.createOutline();
    final front = _front.anchors;
    final side = _side.anchors;

    // The front figure leaves clear negative space beside both arms.
    expect(frontOutline.contains(const Offset(65, 295)), isTrue);
    expect(frontOutline.contains(const Offset(91, 295)), isFalse);
    expect(frontOutline.contains(const Offset(206, 295)), isFalse);
    expect(frontOutline.contains(const Offset(229, 295)), isTrue);
    expect(sideOutline.contains(const Offset(65, 295)), isFalse);
    expect(sideOutline.contains(const Offset(206, 295)), isTrue);
    expect(front.leftShoulder.dy, lessThan(front.rightShoulder.dy));
    expect(side.leftShoulder.dy, greaterThan(side.rightShoulder.dy));
    expect(side.hips.dx - side.head.dx,
        greaterThan(front.hips.dx - front.head.dx));

    // The frontal weight shift is gentle; the turn sets one foot forward.
    expect((front.hips.dx - front.leftAnkle.dx).abs(),
        lessThan((front.hips.dx - front.rightAnkle.dx).abs()));
    expect(front.leftAnkle.dy - front.rightAnkle.dy, inInclusiveRange(4, 10));
    expect(side.rightAnkle.dy - side.leftAnkle.dy, greaterThan(15));
    expect(frontOutline.contains(Offset(front.leftAnkle.dx, front.floorY - 4)),
        isTrue);
    expect(sideOutline.contains(Offset(side.rightAnkle.dx, side.floorY - 4)),
        isTrue);
    expect(sideOutline.contains(Offset(side.leftAnkle.dx, side.floorY - 4)),
        isFalse);
  });

  test('portrait, landscape and square fit the same aspect ratio', () {
    const design = PoseReferenceTemplate.designSize;
    for (final size in [
      const Size(320, 568),
      const Size(700, 390),
      const Size.square(400)
    ]) {
      final preview = Rect.fromLTWH(10, 20, size.width - 30, size.height - 45);
      final g = PoseReferenceGeometry.resolve(
          surface: size, visiblePreview: preview)!;
      expect(g.bounds.center, preview.center);
      expect(g.bounds.height, closeTo(preview.height, 1e-9));
      expect(
          g.bounds.width / g.bounds.height, closeTo(design.aspectRatio, 1e-9));
      final narrow = _geometry(
          surface: size,
          preview: preview,
          placement:
              Rect.fromCenter(center: preview.center, width: 40, height: 240));
      expect(narrow.bounds.width, closeTo(40, 1e-9));
      expect(narrow.bounds.width / narrow.bounds.height,
          closeTo(design.aspectRatio, 1e-9));
    }
  });

  test('preview offsets and clipping preserve the placement transform', () {
    const placement = Rect.fromLTWH(40, 10, 210, 420);
    final g = _geometry(placement: placement);
    final moved = _geometry(
        placement: placement.shift(const Offset(90, 40)),
        preview: _preview.shift(const Offset(90, 40)));
    final anchor = _front.anchors.rightShoulder;
    expect(g.clip, _preview);
    expect(g.bounds.top, closeTo(10, 1e-9));
    expect(g.bounds.left, lessThan(g.clip.left));
    expect(
        (moved.mapPoint(anchor) - g.mapPoint(anchor) - const Offset(90, 40))
            .distance,
        lessThan(1e-9));
    final clipped = _geometry(
        placement: placement, preview: const Rect.fromLTWH(140, 180, 300, 270));
    expect(clipped.clip, isNot(g.clip));
    expect(clipped.mapPoint(anchor), g.mapPoint(anchor));
    final beyondSurface = _geometry(
        placement: placement, preview: const Rect.fromLTWH(-10, -10, 250, 650));
    expect(beyondSurface.clip, const Rect.fromLTRB(0, 0, 240, 600));
  });

  test('mirror reflects local points around the placement center', () {
    final original = _geometry();
    final mirrored = _geometry(mirror: true);
    final width = PoseReferenceTemplate.designSize.width;
    final a = _side.anchors;
    for (final point in [a.rightShoulder, a.leftAnkle, a.hips]) {
      final direct = original.mapPoint(point);
      final reflected = mirrored.mapPoint(point);
      expect(direct.dx + reflected.dx,
          closeTo(2 * original.bounds.center.dx, 1e-9));
      expect(direct.dy, reflected.dy);
      expect(
          (mirrored.mapPoint(Offset(width - point.dx, point.dy)) - direct)
              .distance,
          lessThan(1e-9));
    }
  });

  test('painter clips the physical stroke and keeps interior transparent',
      () async {
    const size = Size(300, 400);
    final g = _geometry(
      surface: size,
      preview: const Rect.fromLTRB(153, 0, 300, 400),
      placement: const Rect.fromLTWH(45, 0, 210, 400),
    );
    final recorder = ui.PictureRecorder();
    PoseReferencePainter(_front, g, .8).paint(Canvas(recorder), size);
    final picture = recorder.endRecording();
    final image = await picture.toImage(300, 400);
    try {
      final data = (await image.toByteData())!;
      int alpha(int x, int y) => data.getUint8((y * 300 + x) * 4 + 3);
      expect(alpha(130, 35), 0);
      expect(alpha(155, 35), 0);
      expect(alpha(154, 12), greaterThan(0));
      // The left half of the crown would have been visible without the clip.
      expect(alpha(148, 11), 0);
    } finally {
      image.dispose();
      picture.dispose();
    }
  });

  testWidgets('template switch replaces both actual strokes; withdrawal hides',
      (tester) async {
    await tester.pumpWidget(_host(const PoseReferenceOverlay(
        template: _front, visiblePreview: _preview, placement: _placement)));
    final first = _painter(tester);
    expect(_paint, paintsExactlyCountTimes(#drawPath, 2));
    expect(
        _paint,
        paints
          ..path(style: PaintingStyle.stroke)
          ..path(style: PaintingStyle.stroke));
    await tester.pumpWidget(_host(const PoseReferenceOverlay(
        template: _side,
        visiblePreview: _preview,
        placement: _placement,
        mirror: true)));
    final second = _painter(tester);
    expect(second.template, _side);
    expect(second.geometry.mirror, isTrue);
    expect(second.shouldRepaint(first), isTrue);
    expect(_paint, paintsExactlyCountTimes(#drawPath, 2));
    await tester.pumpWidget(
        _host(const PoseReferenceOverlay(visiblePreview: _preview)));
    expect(_paint, findsNothing);
  });

  testWidgets('disabled, empty and invalid inputs fully hide the painter',
      (tester) async {
    for (final overlay in [
      const PoseReferenceOverlay(visiblePreview: _preview),
      const PoseReferenceOverlay(
          template: _front, enabled: false, visiblePreview: _preview),
      const PoseReferenceOverlay(
          template: _front, opacity: 0, visiblePreview: _preview),
      const PoseReferenceOverlay(
          template: _front, opacity: -.1, visiblePreview: _preview),
      const PoseReferenceOverlay(
          template: _front, opacity: 1.1, visiblePreview: _preview),
      const PoseReferenceOverlay(
          template: _front, opacity: double.nan, visiblePreview: _preview),
      const PoseReferenceOverlay(
          template: _front, opacity: double.infinity, visiblePreview: _preview),
      const PoseReferenceOverlay(template: _front),
      const PoseReferenceOverlay(template: _front, visiblePreview: Rect.zero),
      const PoseReferenceOverlay(
          template: _front, visiblePreview: _preview, placement: Rect.zero),
      const PoseReferenceOverlay(
          template: _front,
          visiblePreview: Rect.fromLTRB(double.nan, 0, 400, 500)),
      const PoseReferenceOverlay(
          template: _front,
          visiblePreview: Rect.fromLTRB(-1e308, 0, 1e308, 500)),
      const PoseReferenceOverlay(
          template: _front,
          visiblePreview: _preview,
          placement: Rect.fromLTWH(-400, -400, 100, 100)),
    ]) {
      await tester.pumpWidget(_host(const PoseReferenceOverlay(
          template: _front, visiblePreview: _preview)));
      expect(_paint, findsOneWidget);
      await tester.pumpWidget(_host(overlay));
      expect(_paint, findsNothing);
      expect(tester.takeException(), isNull);
    }
  });

  test('repaint tracks template, position, mirror, clip and opacity', () {
    final original = PoseReferencePainter(_front, _geometry(), .8);
    expect(
        PoseReferencePainter(_front, _geometry(), .8).shouldRepaint(original),
        isFalse);
    for (final changed in [
      PoseReferencePainter(_side, _geometry(), .8),
      PoseReferencePainter(_front, _geometry(), .35),
      PoseReferencePainter(_front, _geometry(mirror: true), .8),
      PoseReferencePainter(_front,
          _geometry(placement: _placement.shift(const Offset(0, 5))), .8),
      PoseReferencePainter(_front, _geometry(preview: _preview.deflate(5)), .8),
    ]) {
      expect(changed.shouldRepaint(original), isTrue);
    }
  });

  testWidgets('painted contour passes taps and two-pointer scale through',
      (tester) async {
    var taps = 0;
    var updates = 0;
    await tester.pumpWidget(_host(
      const PoseReferenceOverlay(template: _side, visiblePreview: _preview),
      onTap: () => taps++,
      onScale: () => updates++,
    ));
    final g = _painter(tester).geometry;
    final center = g.mapPoint(const Offset(140, 20));
    await tester.tapAt(center);
    expect(taps, 1);
    final a =
        await tester.startGesture(center - const Offset(30, 0), pointer: 1);
    final b =
        await tester.startGesture(center + const Offset(30, 0), pointer: 2);
    await a.moveBy(const Offset(-30, 0));
    await b.moveBy(const Offset(30, 0));
    await a.up();
    await b.up();
    expect(updates, greaterThan(0));
  });
}
