import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

import 'shot_alignment_coordinates.dart';

export 'shot_alignment_coordinates.dart' show ShotAlignmentState;

/// Display-ready points in [0, 1] relative to the visible preview.
/// Origin is top left. X grows right and Y grows down, after rotation/mirror.
@immutable
class ShotAlignment {
  const ShotAlignment({required this.state, this.subject, this.target});

  final ShotAlignmentState state;
  final Offset? subject, target;
}

typedef AlignmentArrow = ({
  Offset start,
  Offset tip,
  Offset left,
  Offset right,
});

@immutable
class ShotAlignmentGeometry {
  const ShotAlignmentGeometry._({
    required this.visible,
    required this.subject,
    required this.target,
    required this.ringRadius,
    required this.dotRadius,
    required this.aligned,
    required this.arrow,
  });

  static ShotAlignmentGeometry? resolve(
      ShotAlignment data, Rect? visible, Size size) {
    final subjectPoint = data.subject;
    final targetPoint = data.target;
    if (data.state == ShotAlignmentState.hidden ||
        !size.isFinite ||
        size.isEmpty ||
        visible == null ||
        !isAlignmentPreview(visible) ||
        visible.left < 0 ||
        visible.top < 0 ||
        visible.right > size.width ||
        visible.bottom > size.height ||
        subjectPoint == null ||
        targetPoint == null ||
        !isAlignmentPoint(subjectPoint) ||
        !isAlignmentPoint(targetPoint)) {
      return null;
    }
    final subject =
        visible.topLeft + scaleAlignmentVector(subjectPoint, visible);
    final target = visible.topLeft + scaleAlignmentVector(targetPoint, visible);
    // Visual sizes only. The caller owns the alignment state.
    final ring = (visible.shortestSide * .065).clamp(14.0, 36.0).toDouble();
    final dot = ring * .27;
    final aligned = data.state == ShotAlignmentState.aligned;
    final delta = target - subject;
    final length = delta.distance;
    AlignmentArrow? arrow;
    if (!aligned && length.isFinite && length > dot + ring + 22) {
      final direction = delta / length;
      final normal = Offset(-direction.dy, direction.dx);
      final tip = target - direction * (ring + 5);
      final base = tip - direction * 8;
      arrow = (
        start: subject + direction * (dot + 5),
        tip: tip,
        left: base + normal * 4,
        right: base - normal * 4,
      );
    }
    return ShotAlignmentGeometry._(
      visible: visible,
      subject: subject,
      target: target,
      ringRadius: ring,
      dotRadius: dot,
      aligned: aligned,
      arrow: arrow,
    );
  }

  final Rect visible;
  final Offset subject, target;
  final double ringRadius, dotRadius;
  final bool aligned;
  final AlignmentArrow? arrow;
}

class ShotAlignmentPainter extends CustomPainter {
  const ShotAlignmentPainter(this.geometry);
  final ShotAlignmentGeometry geometry;

  @override
  void paint(Canvas canvas, Size size) {
    final g = geometry;
    const shadow = Color(0xB315191B);
    final accent =
        g.aligned ? const Color(0xFF81F0BD) : const Color(0xFFFAFAFA);
    final line = Paint()
      ..style = PaintingStyle.stroke
      ..strokeJoin = StrokeJoin.round
      ..strokeCap = StrokeCap.round;
    void outlined(Path path) {
      canvas.drawPath(
          path,
          line
            ..color = shadow
            ..strokeWidth = 3.5);
      canvas.drawPath(
          path,
          line
            ..color = accent
            ..strokeWidth = 2);
    }

    canvas.save();
    canvas.clipRect(g.visible);
    if (g.arrow case final a?) {
      outlined(Path()
        ..moveTo(a.start.dx, a.start.dy)
        ..lineTo(a.tip.dx, a.tip.dy)
        ..moveTo(a.left.dx, a.left.dy)
        ..lineTo(a.tip.dx, a.tip.dy)
        ..lineTo(a.right.dx, a.right.dy));
    }
    canvas.drawCircle(
        g.target,
        g.ringRadius,
        line
          ..color = shadow
          ..strokeWidth = 4.5);
    canvas.drawCircle(
        g.target,
        g.ringRadius,
        line
          ..color = accent
          ..strokeWidth = 2.5);
    if (g.aligned) {
      final r = math.min(g.ringRadius, 30);
      final p = g.target;
      outlined(Path()
        ..moveTo(p.dx - r * .42, p.dy)
        ..lineTo(p.dx - r * .10, p.dy + r * .28)
        ..lineTo(p.dx + r * .44, p.dy - r * .32));
    } else {
      final fill = Paint()..color = shadow;
      canvas.drawCircle(g.subject, g.dotRadius + 1, fill);
      canvas.drawCircle(g.subject, g.dotRadius, fill..color = accent);
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(ShotAlignmentPainter oldDelegate) {
    final old = oldDelegate.geometry;
    return old.visible != geometry.visible ||
        old.subject != geometry.subject ||
        old.target != geometry.target ||
        old.aligned != geometry.aligned;
  }
}
