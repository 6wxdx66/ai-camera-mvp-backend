import 'dart:ui';

/// Display-only artwork, independent of the native pose evaluator's templates.
enum PoseReferenceTemplate {
  relaxedFront(
    id: 'reference_relaxed_front',
    name: '自然站姿',
    anchors: (
      head: Offset(150, 65),
      rightShoulder: Offset(90, 159),
      leftShoulder: Offset(207, 151),
      hips: Offset(162, 354),
      rightAnkle: Offset(105, 696),
      leftAnkle: Offset(181, 702),
      floorY: 738,
    ),
  ),
  softTurn(
    id: 'reference_soft_turn',
    name: '轻侧身',
    anchors: (
      head: Offset(138, 66),
      rightShoulder: Offset(112, 151),
      leftShoulder: Offset(197, 166),
      hips: Offset(157, 353),
      rightAnkle: Offset(108, 704),
      leftAnkle: Offset(177, 685),
      floorY: 738,
    ),
  );

  const PoseReferenceTemplate({
    required this.id,
    required this.name,
    required this.anchors,
  });

  static const designSize = Size(300, 760);
  final String id;
  final String name;
  // Left and right refer to the subject's anatomy. In the original artwork
  // the subject's right is on screen left; mirroring changes only display.
  final ({
    Offset head,
    Offset rightShoulder,
    Offset leftShoulder,
    Offset hips,
    Offset rightAnkle,
    Offset leftAnkle,
    double floorY,
  }) anchors;

  /// Each call returns a fresh path in shared, screen-independent design units.
  Path createOutline() => switch (this) {
        relaxedFront => _relaxedFront(),
        softTurn => _softTurn(),
      };
}

// The subject settles over their left leg (screen right), while the
// relaxed leg and the more open arm on screen left balance the pose.
Path _relaxedFront() => Path()
  ..moveTo(149, 20)
  ..cubicTo(174, 19, 189, 34, 190, 60)
  ..cubicTo(191, 78, 183, 96, 170, 106)
  ..cubicTo(164, 112, 169, 127, 179, 132)
  ..cubicTo(192, 139, 211, 137, 222, 150)
  ..cubicTo(235, 164, 235, 193, 235, 220)
  ..cubicTo(235, 247, 240, 270, 240, 294)
  ..cubicTo(240, 316, 235, 341, 234, 358)
  // Relaxed hand, drawn as one taper from wrist to rounded fingertips.
  ..cubicTo(234, 369, 236, 379, 233, 391)
  ..cubicTo(230, 404, 224, 414, 219, 412)
  ..cubicTo(212, 410, 217, 391, 217, 382)
  ..cubicTo(217, 373, 219, 365, 219, 356)
  ..cubicTo(220, 331, 222, 309, 218, 291)
  ..cubicTo(213, 267, 210, 242, 207, 223)
  ..cubicTo(206, 215, 203, 214, 202, 224)
  ..cubicTo(200, 248, 194, 277, 196, 300)
  ..cubicTo(198, 326, 210, 347, 209, 377)
  ..cubicTo(209, 422, 200, 464, 197, 511)
  ..cubicTo(194, 541, 201, 569, 199, 600)
  ..cubicTo(197, 640, 192, 675, 192, 701)
  ..cubicTo(192, 712, 198, 716, 201, 724)
  ..cubicTo(205, 734, 197, 738, 184, 738)
  ..cubicTo(172, 738, 161, 736, 162, 728)
  ..cubicTo(163, 718, 169, 712, 170, 702)
  ..cubicTo(174, 671, 165, 634, 165, 601)
  ..cubicTo(165, 569, 169, 542, 166, 514)
  ..cubicTo(163, 479, 160, 452, 157, 432)
  ..cubicTo(156, 424, 153, 424, 151, 431)
  ..cubicTo(142, 458, 134, 489, 129, 518)
  ..cubicTo(124, 541, 130, 567, 128, 592)
  ..cubicTo(125, 625, 115, 665, 116, 696)
  ..cubicTo(115, 705, 121, 716, 114, 722)
  ..cubicTo(107, 730, 85, 733, 72, 730)
  ..cubicTo(64, 728, 65, 722, 72, 718)
  ..cubicTo(81, 711, 94, 707, 94, 696)
  ..cubicTo(95, 666, 90, 633, 93, 598)
  ..cubicTo(95, 569, 102, 542, 101, 514)
  ..cubicTo(99, 471, 98, 425, 104, 382)
  ..cubicTo(108, 352, 119, 324, 116, 295)
  ..cubicTo(114, 269, 103, 242, 97, 222)
  ..cubicTo(95, 214, 92, 215, 89, 223)
  ..cubicTo(80, 246, 75, 271, 73, 291)
  ..cubicTo(70, 315, 77, 338, 81, 357)
  ..cubicTo(84, 367, 90, 378, 91, 392)
  ..cubicTo(93, 405, 90, 410, 85, 409)
  ..cubicTo(77, 408, 70, 392, 67, 382)
  ..cubicTo(64, 373, 66, 367, 63, 358)
  ..cubicTo(56, 337, 49, 316, 50, 294)
  ..cubicTo(50, 268, 57, 246, 63, 221)
  ..cubicTo(69, 192, 70, 169, 82, 156)
  ..cubicTo(93, 144, 116, 144, 128, 133)
  ..cubicTo(135, 126, 136, 114, 130, 108)
  ..cubicTo(117, 97, 110, 83, 110, 63)
  ..cubicTo(109, 36, 124, 21, 149, 20)
  ..close();

// A three-quarter turn towards screen left. The short far shoulder
// recedes into the chest outline; the near arm overlaps the hip.
Path _softTurn() => Path()
  ..moveTo(140, 20)
  ..cubicTo(164, 20, 178, 34, 179, 57)
  ..cubicTo(180, 77, 172, 92, 159, 103)
  ..cubicTo(153, 109, 157, 122, 167, 130)
  ..cubicTo(181, 141, 204, 140, 213, 158)
  ..cubicTo(222, 174, 221, 197, 218, 221)
  ..cubicTo(216, 248, 224, 269, 223, 294)
  ..cubicTo(223, 317, 215, 338, 211, 356)
  ..cubicTo(209, 368, 209, 384, 203, 395)
  ..cubicTo(199, 403, 193, 407, 187, 404)
  // The visible hip starts below the near hand.
  ..cubicTo(190, 436, 190, 473, 190, 508)
  ..cubicTo(189, 538, 196, 565, 195, 595)
  ..cubicTo(194, 633, 188, 661, 188, 685)
  ..cubicTo(187, 694, 192, 704, 188, 711)
  ..cubicTo(182, 718, 166, 719, 151, 717)
  ..cubicTo(139, 716, 137, 711, 144, 706)
  ..cubicTo(151, 700, 166, 696, 166, 684)
  ..cubicTo(169, 651, 160, 619, 160, 590)
  ..cubicTo(160, 560, 164, 539, 157, 510)
  ..cubicTo(151, 483, 151, 455, 147, 425)
  ..cubicTo(133, 454, 127, 486, 124, 517)
  ..cubicTo(120, 547, 127, 567, 126, 597)
  ..cubicTo(124, 632, 117, 675, 119, 703)
  ..cubicTo(119, 716, 125, 726, 116, 733)
  ..cubicTo(109, 739, 85, 739, 70, 736)
  ..cubicTo(58, 734, 61, 727, 71, 722)
  ..cubicTo(82, 716, 95, 715, 96, 703)
  ..cubicTo(99, 676, 89, 635, 90, 601)
  ..cubicTo(90, 569, 95, 544, 96, 514)
  ..cubicTo(96, 474, 99, 441, 108, 404)
  ..cubicTo(100, 409, 95, 401, 93, 389)
  ..cubicTo(90, 378, 93, 367, 93, 355)
  ..cubicTo(92, 338, 89, 324, 89, 307)
  // Left-facing chest leads the waist. The far arm reappears below it.
  ..cubicTo(89, 289, 98, 272, 100, 257)
  ..cubicTo(105, 232, 90, 217, 90, 196)
  ..cubicTo(90, 175, 96, 150, 111, 139)
  ..cubicTo(122, 132, 129, 125, 129, 113)
  ..cubicTo(129, 106, 122, 102, 117, 96)
  ..cubicTo(104, 83, 100, 70, 102, 54)
  ..cubicTo(104, 32, 118, 20, 140, 20)
  ..close()
  // The far forearm meets the outer chest at the point of occlusion.
  ..moveTo(100, 257)
  ..cubicTo(107, 272, 110, 294, 108, 318)
  ..cubicTo(106, 334, 104, 346, 105, 355)
  ..cubicTo(105, 372, 110, 389, 108, 404)
  // The near inner arm follows the waist, then joins the palm at the hip.
  ..moveTo(191, 196)
  ..cubicTo(194, 219, 186, 244, 190, 270)
  ..cubicTo(195, 297, 193, 323, 190, 342)
  ..cubicTo(187, 352, 184, 360, 181, 370)
  ..cubicTo(177, 385, 179, 400, 187, 404);
