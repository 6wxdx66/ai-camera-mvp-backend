import 'package:material_ui/material_ui.dart';
import 'package:flutter/gestures.dart';
import 'edit_recipe.dart';

class CropSurface extends StatefulWidget {
  const CropSurface(
      {super.key,
      required this.image,
      required this.imageSize,
      required this.crop,
      required this.ratio,
      required this.active,
      required this.onChanged});
  final Widget image;
  final Size imageSize;
  final Rect crop;
  final double? ratio;
  final bool active;
  final ValueChanged<Rect> onChanged;
  @override
  State<CropSurface> createState() => _CropSurfaceState();
}

class _CropSurfaceState extends State<CropSurface> {
  Offset? _down;
  Rect? _start;
  CropCorner? _corner;
  Size? _layout;
  @override
  Widget build(BuildContext context) => LayoutBuilder(builder: (context, box) {
        final size = box.biggest;
        if (_layout != size) {
          _down = null;
          _start = null;
          _layout = size;
        }
        final imageRect = CropMath.imageRect(widget.imageSize, size);
        final rect = Rect.fromLTWH(
            imageRect.left + widget.crop.left * imageRect.width,
            imageRect.top + widget.crop.top * imageRect.height,
            widget.crop.width * imageRect.width,
            widget.crop.height * imageRect.height);
        if (!widget.active) {
          final croppedSize = Size(widget.imageSize.width * widget.crop.width,
              widget.imageSize.height * widget.crop.height);
          final view = CropMath.imageRect(croppedSize, size);
          final width = view.width / widget.crop.width,
              height = view.height / widget.crop.height;
          return Stack(children: [
            Positioned.fromRect(
                rect: view,
                child: ClipRect(
                    child: OverflowBox(
                        alignment: Alignment.topLeft,
                        minWidth: width,
                        maxWidth: width,
                        minHeight: height,
                        maxHeight: height,
                        child: Transform.translate(
                            offset: Offset(-widget.crop.left * width,
                                -widget.crop.top * height),
                            child: SizedBox(
                                width: width,
                                height: height,
                                child: widget.image)))))
          ]);
        }
        Offset normalized(Offset point) => Offset(
            (point.dx - imageRect.left) / imageRect.width,
            (point.dy - imageRect.top) / imageRect.height);
        return GestureDetector(
            key: const ValueKey('editor-crop-surface'),
            behavior: HitTestBehavior.opaque,
            dragStartBehavior: DragStartBehavior.down,
            onPanStart: (d) {
              if (!imageRect.inflate(.01).contains(d.localPosition)) return;
              final corners = [
                rect.topLeft,
                rect.topRight,
                rect.bottomLeft,
                rect.bottomRight
              ];
              _corner = null;
              for (var i = 0; i < corners.length; i++) {
                if ((d.localPosition - corners[i]).distance <= 24) {
                  _corner = CropCorner.values[i];
                  break;
                }
              }
              if (_corner == null && !rect.contains(d.localPosition)) return;
              _down = normalized(d.localPosition);
              _start = widget.crop;
            },
            onPanUpdate: (d) {
              if (_down == null || _start == null) return;
              final point = normalized(d.localPosition);
              widget.onChanged(_corner == null
                  ? CropMath.move(_start!, point - _down!)
                  : CropMath.resize(_start!, _corner!, point,
                      ratio: widget.ratio,
                      imageAspect: widget.imageSize.aspectRatio));
            },
            onPanEnd: (_) {
              _down = null;
              _start = null;
            },
            onPanCancel: () {
              _down = null;
              _start = null;
            },
            child: Stack(children: [
              Positioned.fromRect(rect: imageRect, child: widget.image),
              Positioned.fill(
                  child: IgnorePointer(
                      child:
                          CustomPaint(painter: _CropPainter(imageRect, rect))))
            ]));
      });
}

class _CropPainter extends CustomPainter {
  _CropPainter(this.image, this.crop);
  final Rect image, crop;
  @override
  void paint(Canvas canvas, Size size) {
    final mask = Path()
      ..fillType = PathFillType.evenOdd
      ..addRect(image)
      ..addRect(crop);
    canvas.drawPath(mask, Paint()..color = Colors.black54);
    final border = Paint()
      ..color = Colors.white
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    canvas.drawRect(crop, border);
    final line = Paint()
      ..color = Colors.white54
      ..strokeWidth = .7;
    for (var i = 1; i < 3; i++) {
      canvas.drawLine(Offset(crop.left + crop.width * i / 3, crop.top),
          Offset(crop.left + crop.width * i / 3, crop.bottom), line);
      canvas.drawLine(Offset(crop.left, crop.top + crop.height * i / 3),
          Offset(crop.right, crop.top + crop.height * i / 3), line);
    }
    for (final point in [
      crop.topLeft,
      crop.topRight,
      crop.bottomLeft,
      crop.bottomRight
    ]) {
      canvas.drawCircle(point, 5, Paint()..color = Colors.white);
    }
  }

  @override
  bool shouldRepaint(covariant _CropPainter old) =>
      old.image != image || old.crop != crop;
}
