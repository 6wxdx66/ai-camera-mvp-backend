import 'package:flutter/widgets.dart';

import 'vision_coordinate_mapper.dart';
import 'vision_event.dart';
import 'vision_pose_stabilizer.dart';
import 'vision_session_controller.dart';

class VisionOverlayOptions {
  const VisionOverlayOptions(
      {this.boxes = false,
      this.points = false,
      this.skeleton = false,
      this.names = false,
      this.stable = false,
      this.compact = false});

  final bool boxes, points, skeleton, names;
  final bool stable, compact;
  bool get enabled => boxes || points || skeleton || names;

  VisionOverlayOptions copyWith(
          {bool? boxes,
          bool? points,
          bool? skeleton,
          bool? names,
          bool? stable,
          bool? compact}) =>
      VisionOverlayOptions(
          boxes: boxes ?? this.boxes,
          points: points ?? this.points,
          skeleton: skeleton ?? this.skeleton,
          names: names ?? this.names,
          stable: stable ?? this.stable,
          compact: compact ?? this.compact);

  Map<String, bool> toJson() => {
        'boxes': boxes,
        'points': points,
        'skeleton': skeleton,
        'names': names,
        'stable': stable,
        'compact': compact,
      };
}

const _bones = [
  ('leftShoulder', 'rightShoulder'),
  ('leftShoulder', 'leftElbow'),
  ('leftElbow', 'leftWrist'),
  ('rightShoulder', 'rightElbow'),
  ('rightElbow', 'rightWrist'),
  ('leftShoulder', 'leftHip'),
  ('rightShoulder', 'rightHip'),
  ('leftHip', 'rightHip'),
  ('leftHip', 'leftKnee'),
  ('leftKnee', 'leftAnkle'),
  ('rightHip', 'rightKnee'),
  ('rightKnee', 'rightAnkle'),
];

class VisionOverlaySubject {
  VisionOverlaySubject(
      {required this.box,
      required this.boxSource,
      required this.points,
      required this.bones});

  final Rect? box;
  final VisionBoxSource? boxSource;
  final Map<String, Offset> points;
  final List<(Offset, Offset)> bones;
}

/// The same projected primitives are used for painting and on-demand diagnostics.
class VisionOverlayScene {
  VisionOverlayScene._(this.visible, this.subjects);

  final Rect visible;
  final List<VisionOverlaySubject> subjects;

  static VisionOverlayScene? project({
    required String? sessionId,
    required VisionGeometryEvent? geometry,
    required VisionResultEvent? result,
    required Size size,
    required double dpr,
    required VisionOverlayOptions options,
    VisionDisplayPose? display,
  }) {
    if (sessionId == null ||
        geometry == null ||
        geometry.header.sessionId != sessionId) return null;
    final mapper = VisionCoordinateMapper.create(geometry, size, dpr);
    if (mapper == null) return null;
    final visible = mapper.visible;
    final subjects = <VisionOverlaySubject>[];
    if (!options.enabled ||
        result == null ||
        result.header.sessionId != sessionId ||
        result.geometryId != geometry.geometryId)
      return VisionOverlayScene._(visible, subjects);

    final stable =
        options.stable && identical(display?.raw, result) ? display : null;
    for (final subject in result.subjects ?? const <VisionSubject>[]) {
      final displayBox = stable?.box ?? subject.box;
      final box =
          options.boxes && displayBox != null && subject.boxSource != null
              ? mapper.box(displayBox)
              : null;
      final mapped = <String, Offset>{};
      final points = <String, Offset>{};
      if (options.points || options.names || options.skeleton) {
        for (final keypoint in subject.keypoints) {
          final position = stable?.points[keypoint.name] ?? keypoint.position;
          if (!keypoint.valid || position == null) continue;
          final point = mapper.point(position.x, position.y);
          if (point == null) continue;
          mapped[keypoint.name] = point;
          if ((options.points || options.names) && visible.contains(point)) {
            points[keypoint.name] = point;
          }
        }
      }
      final bones = <(Offset, Offset)>[];
      if (options.skeleton) {
        for (final (start, end) in _bones) {
          final a = mapped[start], b = mapped[end];
          if (a == null || b == null) continue;
          final segment = _clipSegment(a, b, visible);
          if (segment != null) bones.add(segment);
        }
      }
      if (box != null || points.isNotEmpty || bones.isNotEmpty) {
        subjects.add(VisionOverlaySubject(
            box: box,
            boxSource: subject.boxSource,
            points: points,
            bones: bones));
      }
    }
    return VisionOverlayScene._(visible, subjects);
  }
}

(Offset, Offset)? _clipSegment(Offset a, Offset b, Rect bounds) {
  final delta = b - a;
  if (!delta.isFinite || delta == Offset.zero) return null;
  var low = 0.0, high = 1.0;
  for (final (normal, distance) in [
    (-delta.dx, a.dx - bounds.left),
    (delta.dx, bounds.right - a.dx),
    (-delta.dy, a.dy - bounds.top),
    (delta.dy, bounds.bottom - a.dy),
  ]) {
    if (normal == 0) {
      if (distance < 0) return null;
      continue;
    }
    final t = distance / normal;
    if (normal < 0 && t > low) low = t;
    if (normal > 0 && t < high) high = t;
    if (low >= high) return null;
  }
  return (a + delta * low, a + delta * high);
}

class VisionPoseOverlay extends StatelessWidget {
  const VisionPoseOverlay(
      {super.key,
      required this.controller,
      required this.options,
      required this.stabilizer});

  final VisionSessionController controller;
  final ValueNotifier<VisionOverlayOptions> options;
  final VisionPoseStabilizer stabilizer;

  @override
  Widget build(BuildContext context) => ValueListenableBuilder(
        valueListenable: options,
        builder: (context, value, _) => value.enabled
            ? IgnorePointer(
                child: RepaintBoundary(
                    child: CustomPaint(
                        painter: VisionOverlayPainter(controller, value,
                            MediaQuery.devicePixelRatioOf(context),
                            stabilizer: stabilizer))))
            : const SizedBox.shrink(),
      );
}

class VisionOverlayPainter extends CustomPainter {
  VisionOverlayPainter(this.controller, this.options, this.dpr,
      {this.stabilizer})
      : super(repaint: controller);

  final VisionSessionController controller;
  final VisionOverlayOptions options;
  final double dpr;
  final VisionPoseStabilizer? stabilizer;

  VisionOverlayScene? scene(Size size) => VisionOverlayScene.project(
        sessionId: controller.sessionId,
        geometry: controller.geometry,
        result: controller.result,
        size: size,
        dpr: dpr,
        options: options,
        display: stabilizer?.displayFor(controller.result),
      );

  @override
  void paint(Canvas canvas, Size size) {
    final projection = scene(size);
    final timeline = controller.timeline;
    if (timeline != null) {
      final drawable = projection?.subjects.isNotEmpty == true;
      final reason = drawable
          ? 'drawable'
          : controller.result?.subjects?.isNotEmpty != true
              ? timeline.displayReason
              : projection == null
                  ? 'projectionUnavailable'
                  : 'noDrawablePrimitives';
      timeline.projection(drawable, reason,
          result: controller.result, geometry: controller.geometry);
    }
    if (projection == null || projection.subjects.isEmpty) return;
    final outline = Paint()
      ..color = const Color(0xFF51EDC1)
      ..style = PaintingStyle.stroke
      ..strokeWidth = 1.5;
    final line = Paint()
      ..color = const Color(0xDD86CBFF)
      ..strokeWidth = 1.5
      ..strokeCap = StrokeCap.round;
    final dot = Paint()..color = const Color(0xFFFFDD70);
    final border = Paint()..color = const Color(0xCE161616);
    canvas.save();
    canvas.clipRect(projection.visible);
    for (final subject in projection.subjects) {
      final box = subject.box;
      if (box != null) canvas.drawRect(box, outline);
      for (final (a, b) in subject.bones) {
        canvas.drawLine(a, b, line);
      }
      for (final point in subject.points.entries) {
        if (options.points) {
          canvas.drawCircle(point.value, 3.5, border);
          canvas.drawCircle(point.value, 2.4, dot);
        }
        if (options.names) {
          final label = TextPainter(
              textDirection: TextDirection.ltr,
              text: TextSpan(
                  text: point.key,
                  style: const TextStyle(
                      fontSize: 10,
                      color: Color(0xFFFFE788),
                      backgroundColor: Color(0xC0000000))))
            ..layout();
          label.paint(canvas, point.value + const Offset(5, -6));
          label.dispose();
        }
      }
    }
    canvas.restore();
  }

  @override
  bool shouldRepaint(VisionOverlayPainter oldDelegate) =>
      oldDelegate.controller != controller ||
      oldDelegate.options != options ||
      oldDelegate.dpr != dpr ||
      oldDelegate.stabilizer != stabilizer;
}
