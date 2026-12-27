import 'package:material_ui/material_ui.dart';

import 'vision_calibration_annotation.dart';

class VisionCalibrationCanvas extends StatefulWidget {
  const VisionCalibrationCanvas({
    super.key,
    required this.image,
    required this.imageSize,
    required this.transform,
    required this.marks,
    required this.selected,
    required this.onMark,
  });

  final ImageProvider image;
  final Size imageSize;
  final TransformationController transform;
  final Map<String, CalibrationMark> marks;
  final String selected;
  final ValueChanged<CalibrationMark>? onMark;

  @override
  State<VisionCalibrationCanvas> createState() =>
      _VisionCalibrationCanvasState();
}

class _VisionCalibrationCanvasState extends State<VisionCalibrationCanvas> {
  final _pointers = <int>{};
  bool _usedTwoFingers = false;

  @override
  Widget build(BuildContext context) =>
      LayoutBuilder(builder: (_, constraints) {
        final viewport = constraints.biggest;
        final mapping = CalibrationImageMapping(
            viewport, widget.imageSize, widget.transform.value);
        return ClipRect(
          child: Stack(fit: StackFit.expand, children: [
            Listener(
              onPointerDown: (event) {
                if (_pointers.isEmpty) _usedTwoFingers = false;
                _pointers.add(event.pointer);
                if (_pointers.length > 1) _usedTwoFingers = true;
              },
              onPointerUp: (event) => _pointers.remove(event.pointer),
              onPointerCancel: (event) {
                _usedTwoFingers = true;
                _pointers.remove(event.pointer);
              },
              child: GestureDetector(
                key: const ValueKey('calibration-viewport'),
                behavior: HitTestBehavior.opaque,
                onTapUp: widget.onMark == null
                    ? null
                    : (details) {
                        if (_usedTwoFingers) return;
                        final mark = CalibrationImageMapping(viewport,
                                widget.imageSize, widget.transform.value)
                            .markAt(details.localPosition);
                        if (mark != null) widget.onMark!(mark);
                      },
                child: InteractiveViewer(
                  transformationController: widget.transform,
                  maxScale: 8,
                  child: SizedBox.fromSize(
                    size: viewport,
                    child: Stack(children: [
                      Positioned.fromRect(
                        rect: mapping.fittedRect,
                        child: Image(
                          key: const ValueKey('calibration-marker-surface'),
                          image: widget.image,
                          fit: BoxFit.contain,
                        ),
                      ),
                    ]),
                  ),
                ),
              ),
            ),
            IgnorePointer(
              child: ListenableBuilder(
                listenable: widget.transform,
                builder: (_, __) => CustomPaint(
                  painter: _MarkerPainter(
                    CalibrationImageMapping(
                        viewport, widget.imageSize, widget.transform.value),
                    Map.of(widget.marks),
                    widget.selected,
                  ),
                ),
              ),
            ),
          ]),
        );
      });
}

class _MarkerPainter extends CustomPainter {
  const _MarkerPainter(this.mapping, this.marks, this.selected);

  final CalibrationImageMapping mapping;
  final Map<String, CalibrationMark> marks;
  final String selected;

  @override
  void paint(Canvas canvas, Size size) {
    for (final entry in marks.entries) {
      final point = mapping.positionOf(entry.value.pixels);
      if (!(Offset.zero & size).contains(point)) continue;
      final color =
          entry.key == selected ? Colors.amberAccent : Colors.cyanAccent;
      for (final (stroke, width) in [(Colors.black, 3.0), (color, 1.0)]) {
        final paint = Paint()
          ..color = stroke
          ..strokeWidth = width;
        // Leave a gap at the center so the ruler itself remains visible.
        for (final axis in [const Offset(1, 0), const Offset(0, 1)]) {
          canvas.drawLine(point - axis * 8, point - axis * 2, paint);
          canvas.drawLine(point + axis * 2, point + axis * 8, paint);
        }
      }
      final label = TextPainter(
        text: TextSpan(
          text: entry.key,
          style: TextStyle(
              color: color,
              shadows: const [Shadow(blurRadius: 3)],
              fontSize: 12,
              fontWeight: FontWeight.bold),
        ),
        textDirection: TextDirection.ltr,
      )..layout();
      label.paint(
          canvas,
          Offset(
            point.dx + 10 + label.width <= size.width
                ? point.dx + 10
                : point.dx - 10 - label.width,
            point.dy >= label.height + 3
                ? point.dy - label.height - 3
                : point.dy + 3,
          ));
      label.dispose();
    }
  }

  @override
  bool shouldRepaint(_MarkerPainter oldDelegate) => true;
}
