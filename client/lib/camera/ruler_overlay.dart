import 'dart:math' as math;

import 'package:material_ui/material_ui.dart';

/// 按 ruler.svg 的坐标画透明标尺。
///
/// 标尺是 0~1 归一化坐标：
/// - 中心十字线：0.5
/// - A 点：(0.2, 0.3)
/// - B 点：(0.8, 0.7)
/// - 四角：TL / TR / BL / BR
///
/// 白色背景不绘制，避免挡住 CameraX 预览。
class RulerPainter extends CustomPainter {
  RulerPainter({
    required this.visible,
    this.tapNormalized,
  });

  final bool visible;
  final Offset? tapNormalized;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    if (visible) _paintRuler(canvas, size);
    final tap = tapNormalized;
    if (tap != null) _paintTap(canvas, size, tap);
  }

  void _paintRuler(Canvas canvas, Size size) {
    final border = Rect.fromLTWH(
      size.width * 0.02,
      size.height * 0.02,
      size.width * 0.96,
      size.height * 0.96,
    );
    _strokeRect(canvas, border, 2.2);

    _dashedLine(
      canvas,
      Offset(size.width * 0.5, size.height * 0.02),
      Offset(size.width * 0.5, size.height * 0.98),
    );
    _dashedLine(
      canvas,
      Offset(size.width * 0.02, size.height * 0.5),
      Offset(size.width * 0.98, size.height * 0.5),
    );

    final minSide = math.min(size.width, size.height);
    // 左上红圆
    final redCenter = Offset(size.width * 0.06, size.height * 0.06);
    canvas.drawCircle(
      redCenter,
      minSide * 0.02 + 1.5,
      Paint()..color = Colors.white,
    );
    canvas.drawCircle(
      redCenter,
      minSide * 0.02,
      Paint()..color = Colors.red,
    );

    // 右上绿方块
    final greenRect = Rect.fromLTWH(
      size.width * 0.92,
      size.height * 0.04,
      size.width * 0.04,
      size.height * 0.04,
    );
    canvas.drawRect(greenRect.inflate(1.5), Paint()..color = Colors.white);
    canvas.drawRect(greenRect, Paint()..color = Colors.green);

    // 左下蓝三角
    final triangle = Path()
      ..moveTo(size.width * 0.04, size.height * 0.96)
      ..lineTo(size.width * 0.06, size.height * 0.92)
      ..lineTo(size.width * 0.08, size.height * 0.96)
      ..close();
    final triangleHalo = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3;
    canvas.drawPath(triangle, triangleHalo);
    canvas.drawPath(triangle, Paint()..color = Colors.blue);

    // 右下黄 X
    _line(
      canvas,
      Offset(size.width * 0.92, size.height * 0.92),
      Offset(size.width * 0.96, size.height * 0.96),
      const Color(0xFFBB9900),
      4,
    );
    _line(
      canvas,
      Offset(size.width * 0.96, size.height * 0.92),
      Offset(size.width * 0.92, size.height * 0.96),
      const Color(0xFFBB9900),
      4,
    );

    // 角标
    _label(canvas, size, 'TL / LEFT TOP', 0.09, 0.09);
    _label(canvas, size, 'TR / RIGHT TOP', 0.66, 0.10);
    _label(canvas, size, 'BL / LEFT BOTTOM', 0.09, 0.92);
    _label(canvas, size, 'BR / RIGHT BOTTOM', 0.62, 0.90);
    _label(canvas, size, 'LEFT → RIGHT', 0.35, 0.45);

    // 标尺测试点 A / B
    _cross(canvas, size, 0.20, 0.30);
    _cross(canvas, size, 0.80, 0.70);
    _label(canvas, size, 'A (0.2,0.3)', 0.215, 0.29);
    _label(canvas, size, 'B (0.8,0.7)', 0.60, 0.685);
  }

  void _paintTap(Canvas canvas, Size size, Offset tap) {
    final center = Offset(
      tap.dx.clamp(0.0, 1.0) * size.width,
      tap.dy.clamp(0.0, 1.0) * size.height,
    );
    canvas.drawCircle(center, 10, Paint()..color = Colors.white);
    canvas.drawCircle(center, 7, Paint()..color = Colors.black);
    canvas.drawLine(
      center.translate(-14, 0),
      center.translate(14, 0),
      Paint()
        ..color = Colors.white
        ..strokeWidth = 3,
    );
    canvas.drawLine(
      center.translate(0, -14),
      center.translate(0, 14),
      Paint()
        ..color = Colors.white
        ..strokeWidth = 3,
    );
    _text(
      canvas,
      size,
      'x=${tap.dx.toStringAsFixed(2)}  y=${tap.dy.toStringAsFixed(2)}',
      center.dx + 12,
      center.dy - 28,
      color: Colors.white,
      fontSize: 12,
    );
  }

  void _cross(Canvas canvas, Size size, double nx, double ny) {
    final x = nx * size.width;
    final y = ny * size.height;
    final dx = size.width * 0.02;
    final dy = size.height * 0.02;
    _line(canvas, Offset(x - dx, y), Offset(x + dx, y), Colors.black, 2.5);
    _line(canvas, Offset(x, y - dy), Offset(x, y + dy), Colors.black, 2.5);
  }

  void _strokeRect(Canvas canvas, Rect rect, double width) {
    final halo = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = width + 2;
    final stroke = Paint()
      ..color = Colors.black
      ..style = PaintingStyle.stroke
      ..strokeWidth = width;
    canvas.drawRect(rect, halo);
    canvas.drawRect(rect, stroke);
  }

  void _line(
    Canvas canvas,
    Offset a,
    Offset b,
    Color color,
    double width,
  ) {
    canvas.drawLine(
      a,
      b,
      Paint()
        ..color = Colors.white
        ..strokeWidth = width + 2,
    );
    canvas.drawLine(
      a,
      b,
      Paint()
        ..color = color
        ..strokeWidth = width,
    );
  }

  void _dashedLine(Canvas canvas, Offset a, Offset b) {
    final total = (b - a).distance;
    if (total <= 0) return;
    final direction = (b - a) / total;
    const dash = 10.0;
    const gap = 6.0;
    var distance = 0.0;
    while (distance < total) {
      final start = a + direction * distance;
      final end = a + direction * math.min(distance + dash, total);
      _line(canvas, start, end, const Color(0xFF999999), 1.6);
      distance += dash + gap;
    }
  }

  void _label(
    Canvas canvas,
    Size size,
    String text,
    double nx,
    double ny,
  ) {
    _text(
      canvas,
      size,
      text,
      nx * size.width,
      ny * size.height,
      color: Colors.white,
      fontSize: (size.shortestSide * 0.026).clamp(9.0, 13.0),
    );
  }

  void _text(
    Canvas canvas,
    Size size,
    String text,
    double x,
    double y, {
    required Color color,
    required double fontSize,
  }) {
    final painter = TextPainter(
      text: TextSpan(
        text: text,
        style: TextStyle(
          color: color,
          fontSize: fontSize,
          fontWeight: FontWeight.w600,
          shadows: const [
            Shadow(color: Colors.black87, blurRadius: 3, offset: Offset(0, 1)),
          ],
        ),
      ),
      textDirection: TextDirection.ltr,
    )..layout(maxWidth: size.width);
    painter.paint(canvas, Offset(x, y));
  }

  @override
  bool shouldRepaint(covariant RulerPainter oldDelegate) {
    return oldDelegate.visible != visible ||
        oldDelegate.tapNormalized != tapNormalized;
  }
}
