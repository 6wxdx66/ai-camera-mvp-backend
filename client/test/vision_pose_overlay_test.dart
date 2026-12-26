import 'dart:ui';

import 'package:flutter_test/flutter_test.dart';
import 'package:photo_app/vision/vision_coordinate_mapper.dart';
import 'package:photo_app/vision/vision_event.dart';
import 'package:photo_app/vision/vision_pose_overlay.dart';

const _header = VisionEventHeader(
    version: 1, sessionId: 'session', eventSeq: 1, emittedAtMs: 1);
const _back = <double>[1440, 0, -180, 0, 1920, 0, 0, 0, 1];
const _front = <double>[-1440, 0, 1260, 0, 1920, 0, 0, 0, 1];
const _logical = Size(540, 960);

VisionGeometryEvent geometry(
  List<double> matrix, {
  int width = 1080,
  int height = 1920,
  int rotation = 0,
  bool front = false,
  VisionRect<double>? content,
}) =>
    VisionGeometryEvent(_header,
        geometryId: 1,
        lens: front ? VisionLens.front : VisionLens.back,
        aspectRatio: VisionAspectRatio.fourThree,
        analysisSizePx: const VisionPixelSize(600, 800),
        analysisCropPx: const VisionRect(0, 0, 600, 800),
        rotationDegrees: rotation,
        space: VisionCoordinateSpace.uprightCropNormalized,
        previewMirrored: front,
        previewSizePx: VisionPixelSize(width, height),
        contentRectPx:
            content ?? VisionRect(0, 0, width.toDouble(), height.toDouble()),
        toPreviewPx: matrix);

void main() {
  test(
      'v1 rear and front fixtures transform physical pixels to local pixels once',
      () {
    final back = VisionCoordinateMapper.create(geometry(_back), _logical, 2)!;
    final front = VisionCoordinateMapper.create(
        geometry(_front, front: true), _logical, 2)!;
    expect(back.point(.25, .5), const Offset(90, 480));
    expect(front.point(.25, .5), const Offset(450, 480));
    expect(
        VisionCoordinateMapper.create(
                geometry(_back), const Size(1080, 1920), 1)!
            .point(.25, .5),
        const Offset(180, 960));
    expect(
        VisionCoordinateMapper.create(
                geometry(_front, front: true), const Size(1080, 1920), 1)!
            .point(.25, .5),
        const Offset(900, 960));
  });

  test('rotated landscape uses matrix as issued and rejects stale layout', () {
    final native = geometry([1920, 0, 0, 0, 1080, 0, 0, 0, 1],
        width: 1920, height: 1080, rotation: 90);
    final mapper =
        VisionCoordinateMapper.create(native, const Size(960, 540), 2)!;
    expect(mapper.point(.25, .5), const Offset(240, 270));
    expect(VisionCoordinateMapper.create(native, _logical, 2), isNull);
  });

  test('visible rectangle preserves inset and clips only within the local view',
      () {
    final mapper = VisionCoordinateMapper.create(
        geometry(_back, content: const VisionRect(60, 200, 1020, 1720)),
        _logical,
        2)!;
    expect(mapper.visible, const Rect.fromLTRB(30, 100, 510, 860));
    expect(mapper.box(const VisionRect(0, 0, .5, .5)),
        const Rect.fromLTRB(30, 100, 270, 480));
    expect(mapper.box(const VisionRect(0, 0, .05, .05)), isNull);
  });

  test('boxes map all four corners and invalid homographies are rejected', () {
    final mapped = VisionCoordinateMapper.create(
        geometry([400, -100, 100, -120, 500, 140, 0, 0, 1],
            width: 600, height: 600),
        const Size(300, 300),
        2)!;
    expect(mapped.box(const VisionRect(.2, .2, .8, .8)),
        const Rect.fromLTRB(50, 72, 200, 258));
    expect(
        VisionCoordinateMapper.create(
            geometry([1, 0, 0, 1, 0, 0, 0, 0, 1]), _logical, 2),
        isNull);
    expect(
        VisionCoordinateMapper.create(
            geometry([1, 0, 0, 0, double.nan, 0, 0, 0, 1]), _logical, 2),
        isNull);
    final projective = VisionCoordinateMapper.create(
        geometry([1, 0, 0, 0, 1, 0, 1, 0, -.5]), _logical, 2)!;
    expect(projective.point(.50000000001, .3), isNull);
    expect(projective.box(const VisionRect(.2, .1, .8, .9)), isNull);
  });

  test('valid visible points and clipped bones stay within each subject', () {
    VisionKeypoint valid(String name, double x, double y) =>
        VisionKeypoint(name: name, valid: true, position: VisionPoint(x, y));
    final result = VisionResultEvent(_header,
        geometryId: 1,
        frameId: 1,
        frameReceivedAtMs: 0,
        completedAtMs: 1,
        status: VisionResultStatus.partial,
        subjects: [
          VisionSubject(subjectId: 'one', keypoints: [
            valid('leftShoulder', -.1, .25),
            valid('leftElbow', .4, .25),
            const VisionKeypoint(name: 'leftWrist', valid: false),
          ]),
          VisionSubject(
              subjectId: 'two', keypoints: [valid('leftWrist', .5, .4)]),
        ]);
    final scene = VisionOverlayScene.project(
        sessionId: 'session',
        geometry: geometry(_back),
        result: result,
        size: _logical,
        dpr: 2,
        options: const VisionOverlayOptions(
            points: true, boxes: true, skeleton: true))!;
    expect(scene.subjects.first.box, isNull);
    expect(scene.subjects.first.points.keys, ['leftElbow']);
    expect(scene.subjects.first.bones.single.$1.dx, 0);
    expect(scene.subjects.last.points.keys, ['leftWrist']);
    expect(scene.subjects.last.bones, isEmpty);
    expect(
        VisionOverlayScene.project(
            sessionId: 'another',
            geometry: geometry(_back),
            result: result,
            size: _logical,
            dpr: 2,
            options: const VisionOverlayOptions(points: true)),
        isNull);
  });
}
