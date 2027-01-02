import 'dart:math' as math;

import 'package:flutter/widgets.dart';

import 'pose_reference_template.dart';

/// Geometry in the overlay's local logical pixels. Placement and preview
/// share that origin. Placement may extend beyond the preview.
@immutable
final class PoseReferenceGeometry {
  const PoseReferenceGeometry._(
      this.clip, this.bounds, this.scale, this.mirror);

  static PoseReferenceGeometry? resolve({
    required Size surface,
    required Rect? visiblePreview,
    Rect? placement,
    bool mirror = false,
  }) {
    if (!surface.isFinite ||
        surface.isEmpty ||
        visiblePreview == null ||
        !_valid(visiblePreview)) {
      return null;
    }
    final clip = visiblePreview.intersect(Offset.zero & surface);
    final area = placement ?? visiblePreview;
    if (clip.isEmpty || !_valid(area)) return null;

    const design = PoseReferenceTemplate.designSize;
    final scale =
        math.min(area.width / design.width, area.height / design.height);
    final size = design * scale;
    final origin = area.topLeft +
        Offset((area.width - size.width) / 2, (area.height - size.height) / 2);
    final bounds = origin & size;
    if (!_valid(bounds) || !clip.overlaps(bounds)) return null;
    return PoseReferenceGeometry._(clip, bounds, scale, mirror);
  }

  static bool _valid(Rect rect) =>
      rect.isFinite &&
      rect.width.isFinite &&
      rect.height.isFinite &&
      !rect.isEmpty;

  final Rect clip;
  final Rect bounds;
  final double scale;
  final bool mirror;

  /// The clip never relocates anchors. Mirroring preserves their anatomical IDs.
  Offset mapPoint(Offset designPoint) => Offset(
        mirror
            ? bounds.right - designPoint.dx * scale
            : bounds.left + designPoint.dx * scale,
        bounds.top + designPoint.dy * scale,
      );
}

/// Transparent reference artwork for a bounded preview layer.
class PoseReferenceOverlay extends StatelessWidget {
  const PoseReferenceOverlay({
    super.key,
    this.template,
    this.enabled = true,
    this.visiblePreview,
    this.placement,
    this.opacity = .8,
    this.mirror = false,
  });

  final PoseReferenceTemplate? template;
  final bool enabled;
  final Rect? visiblePreview;
  final Rect? placement;
  final double opacity;
  final bool mirror;

  @override
  Widget build(BuildContext context) {
    final artwork = template;
    if (!enabled ||
        artwork == null ||
        !opacity.isFinite ||
        opacity <= 0 ||
        opacity > 1) {
      return const SizedBox.shrink();
    }
    return LayoutBuilder(builder: (context, constraints) {
      final geometry = PoseReferenceGeometry.resolve(
        surface: constraints.biggest,
        visiblePreview: visiblePreview,
        placement: placement,
        mirror: mirror,
      );
      if (geometry == null) return const SizedBox.shrink();
      return IgnorePointer(
        child: CustomPaint(
          size: constraints.biggest,
          painter: PoseReferencePainter(artwork, geometry, opacity),
        ),
      );
    });
  }
}

class PoseReferencePainter extends CustomPainter {
  PoseReferencePainter(this.template, this.geometry, this.opacity)
      : _outline = template.createOutline();

  final PoseReferenceTemplate template;
  final PoseReferenceGeometry geometry;
  final double opacity;
  final Path _outline;

  @override
  void paint(Canvas canvas, Size size) {
    final g = geometry;
    // Work in local pixels after transforming the path so the stroke stays
    // light in a small viewport and remains readable in a large one.
    final width = (g.bounds.height * .0042).clamp(1.0, 3.4).toDouble();
    final transform =
        Matrix4.diagonal3Values(g.mirror ? -g.scale : g.scale, g.scale, 1)
          ..setTranslationRaw(g.mapPoint(Offset.zero).dx, g.bounds.top, 0);
    final outline = _outline.transform(transform.storage);
    final stroke = Paint()
      ..style = PaintingStyle.stroke
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    canvas.save();
    canvas.clipRect(g.clip);
    canvas.drawPath(
      outline,
      stroke
        ..color = const Color(0xFF202526).withValues(alpha: opacity * .52)
        ..strokeWidth = width * 1.9,
    );
    canvas.drawPath(
      outline,
      stroke
        ..color = const Color(0xFFFFFCF7).withValues(alpha: opacity)
        ..strokeWidth = width,
    );
    canvas.restore();
  }

  @override
  bool shouldRepaint(covariant PoseReferencePainter oldDelegate) =>
      template != oldDelegate.template ||
      opacity != oldDelegate.opacity ||
      geometry.bounds != oldDelegate.geometry.bounds ||
      geometry.clip != oldDelegate.geometry.clip ||
      geometry.mirror != oldDelegate.geometry.mirror;
}
