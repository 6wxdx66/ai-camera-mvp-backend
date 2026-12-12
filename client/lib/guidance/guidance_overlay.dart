import 'package:flutter/material.dart';

import 'guidance_models.dart';

/// 实时引导层：顶部步骤卡 + 中间靶心 + 底部方案。
///
/// 只负责画和点，不持有相机状态。
class GuidanceOverlay extends StatelessWidget {
  const GuidanceOverlay({
    super.key,
    required this.frame,
    required this.countdown,
    required this.onScheme,
    required this.onSkip,
  });

  final GuidanceFrame frame;
  final int? countdown;
  final ValueChanged<String> onScheme;
  final VoidCallback onSkip;

  @override
  Widget build(BuildContext context) {
    return Stack(
      fit: StackFit.expand,
      children: [
        Positioned.fill(
          child: IgnorePointer(
            child: CustomPaint(painter: GuidancePainter(frame: frame)),
          ),
        ),
        Positioned(
          top: 54,
          left: 12,
          right: 12,
          child: _stepCard(context),
        ),
        if (countdown != null)
          Positioned.fill(
            child: IgnorePointer(
              child: Center(
                child: Container(
                  width: 92,
                  height: 92,
                  alignment: Alignment.center,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: Colors.black.withAlpha(170),
                    border: Border.all(color: Colors.white, width: 2),
                  ),
                  child: Text(
                    countdown == 0 ? '拍' : '$countdown',
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 34,
                      fontWeight: FontWeight.bold,
                    ),
                  ),
                ),
              ),
            ),
          ),
        Positioned(
          left: 12,
          right: 12,
          bottom: 86,
          child: _schemeBar(),
        ),
      ],
    );
  }

  Widget _stepCard(BuildContext context) {
    final ready = frame.step == GuidanceStep.ready;
    final manual = frame.step == GuidanceStep.manual;
    return Material(
      color: Colors.black.withAlpha(170),
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.fromLTRB(12, 10, 8, 10),
        child: Column(
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Row(
              children: [
                Icon(
                  ready ? Icons.check_circle : Icons.assistant_navigation,
                  color: ready ? Colors.greenAccent : Colors.white,
                  size: 18,
                ),
                const SizedBox(width: 6),
                Expanded(
                  child: Text(
                    frame.title,
                    style: const TextStyle(
                      color: Colors.white,
                      fontSize: 13,
                      fontWeight: FontWeight.w700,
                    ),
                  ),
                ),
                if (!manual)
                  TextButton(
                    onPressed: onSkip,
                    style: TextButton.styleFrom(
                      minimumSize: const Size(40, 28),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      foregroundColor: Colors.white70,
                    ),
                    child: const Text('跳过', style: TextStyle(fontSize: 11)),
                  )
                else
                  TextButton(
                    onPressed: onSkip,
                    style: TextButton.styleFrom(
                      minimumSize: const Size(40, 28),
                      padding: const EdgeInsets.symmetric(horizontal: 8),
                      foregroundColor: Colors.white70,
                    ),
                    child: const Text('打开', style: TextStyle(fontSize: 11)),
                  ),
              ],
            ),
            const SizedBox(height: 4),
            Text(
              frame.instruction,
              style: const TextStyle(color: Colors.white, fontSize: 12, height: 1.35),
            ),
            if (frame.reason.isNotEmpty) ...[
              const SizedBox(height: 5),
              Row(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  const Icon(Icons.lightbulb_outline, color: Colors.amber, size: 13),
                  const SizedBox(width: 4),
                  Expanded(
                    child: Text(
                      frame.reason,
                      style: const TextStyle(color: Colors.white70, fontSize: 11, height: 1.3),
                    ),
                  ),
                ],
              ),
            ],
            if (!manual) ...[
              const SizedBox(height: 6),
              ClipRRect(
                borderRadius: BorderRadius.circular(3),
                child: LinearProgressIndicator(
                  value: frame.progress.clamp(0.0, 1.0).toDouble(),
                  minHeight: 3,
                  backgroundColor: Colors.white24,
                  valueColor: AlwaysStoppedAnimation(
                    ready ? Colors.greenAccent : Colors.white,
                  ),
                ),
              ),
            ],
          ],
        ),
      ),
    );
  }

  Widget _schemeBar() {
    final schemes = _schemeOptions();
    return Material(
      color: Colors.black.withAlpha(150),
      borderRadius: BorderRadius.circular(14),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 6),
        child: Row(
          children: [
            const Padding(
              padding: EdgeInsets.only(left: 4, right: 4),
              child: Icon(Icons.dashboard_customize_outlined, color: Colors.white70, size: 16),
            ),
            Expanded(
              child: SingleChildScrollView(
                scrollDirection: Axis.horizontal,
                child: Row(
                  children: schemes.map((scheme) {
                    final selected = scheme.id == frame.scheme.id;
                    return Padding(
                      padding: const EdgeInsets.symmetric(horizontal: 3),
                      child: ChoiceChip(
                        label: Text(scheme.label),
                        selected: selected,
                        onSelected: (_) => onScheme(scheme.id),
                        backgroundColor: Colors.white10,
                        selectedColor: Colors.white24,
                        labelStyle: TextStyle(
                          color: selected ? Colors.white : Colors.white60,
                          fontSize: 11,
                        ),
                        side: const BorderSide(color: Colors.white24),
                        visualDensity: VisualDensity.compact,
                      ),
                    );
                  }).toList(),
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }

  List<CompositionScheme> _schemeOptions() {
    // UI 需要三套方案；由页面传入 frame.scheme 时无法拿到完整列表，
    // 这里用固定顺序的 id/标签，真正的 target 由引擎按 id 选中。
    return [
      CompositionScheme(
        id: 'center',
        label: '居中',
        reason: '',
        target: Rect.fromLTWH(0.27, 0.13, 0.46, 0.58),
        tags: {'centered'},
      ),
      CompositionScheme(
        id: 'left_third',
        label: '左三分',
        reason: '',
        target: Rect.fromLTWH(0.13, 0.12, 0.42, 0.60),
        tags: {'negative_space'},
      ),
      CompositionScheme(
        id: 'right_third',
        label: '右三分',
        reason: '',
        target: Rect.fromLTWH(0.48, 0.12, 0.42, 0.60),
        tags: {'negative_space'},
      ),
    ];
  }
}

class GuidancePainter extends CustomPainter {
  const GuidancePainter({required this.frame});

  final GuidanceFrame frame;

  @override
  void paint(Canvas canvas, Size size) {
    if (size.width <= 0 || size.height <= 0) return;
    final target = Rect.fromLTRB(
      frame.scheme.target.left * size.width,
      frame.scheme.target.top * size.height,
      frame.scheme.target.right * size.width,
      frame.scheme.target.bottom * size.height,
    );
    final targetRRect = RRect.fromRectAndRadius(target, const Radius.circular(16));

    final overlay = Path()
      ..addRect(Offset.zero & size)
      ..addRRect(targetRRect)
      ..fillType = PathFillType.evenOdd;
    canvas.drawPath(overlay, Paint()..color = Colors.black.withAlpha(55));

    final ready = frame.step == GuidanceStep.ready;
    final border = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 2.2
      ..color = ready ? Colors.greenAccent : Colors.white.withAlpha(230);
    canvas.drawRRect(targetRRect, border);

    // 中心十字
    final center = target.center;
    final cross = Paint()
      ..strokeWidth = 1.2
      ..color = Colors.white.withAlpha(180);
    canvas.drawLine(
      Offset(center.dx - 10, center.dy),
      Offset(center.dx + 10, center.dy),
      cross,
    );
    canvas.drawLine(
      Offset(center.dx, center.dy - 10),
      Offset(center.dx, center.dy + 10),
      cross,
    );

    final subject = frame.subject;
    if (subject != null) {
      final box = Rect.fromLTRB(
        subject.left * size.width,
        subject.top * size.height,
        subject.right * size.width,
        subject.bottom * size.height,
      );
      final subjectPaint = Paint()
        ..style = PaintingStyle.stroke
        ..strokeWidth = 1.8
        ..color = ready ? Colors.greenAccent : Colors.amberAccent;
      canvas.drawRRect(
        RRect.fromRectAndRadius(box, const Radius.circular(10)),
        subjectPaint,
      );
    }

    // 目标四角的小括号
    final bracket = Paint()
      ..style = PaintingStyle.stroke
      ..strokeWidth = 3
      ..color = ready ? Colors.greenAccent : Colors.white;
    const len = 16.0;
    final r = target;
    canvas.drawLine(r.topLeft, r.topLeft + const Offset(len, 0), bracket);
    canvas.drawLine(r.topLeft, r.topLeft + const Offset(0, len), bracket);
    canvas.drawLine(r.topRight, r.topRight + const Offset(-len, 0), bracket);
    canvas.drawLine(r.topRight, r.topRight + const Offset(0, len), bracket);
    canvas.drawLine(r.bottomLeft, r.bottomLeft + const Offset(len, 0), bracket);
    canvas.drawLine(r.bottomLeft, r.bottomLeft + const Offset(0, -len), bracket);
    canvas.drawLine(r.bottomRight, r.bottomRight + const Offset(-len, 0), bracket);
    canvas.drawLine(r.bottomRight, r.bottomRight + const Offset(0, -len), bracket);
  }

  @override
  bool shouldRepaint(covariant GuidancePainter oldDelegate) {
    return oldDelegate.frame != frame;
  }
}
