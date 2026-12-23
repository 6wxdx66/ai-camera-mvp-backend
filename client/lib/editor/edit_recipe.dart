import 'dart:convert';
import 'dart:math' as math;
import 'dart:ui';
import '../camera/capture_request.dart';

enum CropPreset {
  free('自由'),
  original('原始'),
  square('1:1'),
  fourThree('4:3'),
  sixteenNine('16:9');

  const CropPreset(this.label);
  final String label;
}

/// A-only UI contract, not the native PhotoRenderer protocol.
class EditRecipe {
  EditRecipe(
      {this.crop = const Rect.fromLTWH(0, 0, 1, 1),
      this.cropPreset = CropPreset.free,
      this.exposure = 0,
      this.contrast = 0,
      this.saturation = 0,
      Map<String, dynamic>? filter})
      : filter = CaptureRequest.snapshot(
            filter ?? {'id': 'original', 'version': 1, 'strength': 0.0}) {
    if (![exposure, contrast, saturation]
            .every((v) => v.isFinite && v >= -1 && v <= 1) ||
        ![crop.left, crop.top, crop.right, crop.bottom]
            .every((v) => v.isFinite) ||
        crop.left < 0 ||
        crop.top < 0 ||
        crop.right > 1.0000001 ||
        crop.bottom > 1.0000001 ||
        crop.width <= 0 ||
        crop.height <= 0) {
      throw const FormatException('编辑参数超出有效范围');
    }
  }
  final Rect crop;
  final CropPreset cropPreset;
  final double exposure, contrast, saturation;
  final Map<String, dynamic> filter;
  static const cropSpace = 'oriented_original_normalized';
  EditRecipe copy(
          {Rect? crop,
          CropPreset? cropPreset,
          double? exposure,
          double? contrast,
          double? saturation,
          Map<String, dynamic>? filter}) =>
      EditRecipe(
          crop: crop ?? this.crop,
          cropPreset: cropPreset ?? this.cropPreset,
          exposure: exposure ?? this.exposure,
          contrast: contrast ?? this.contrast,
          saturation: saturation ?? this.saturation,
          filter: filter ?? this.filter);
  Map<String, dynamic> toJson() => {
        'version': 1,
        'parameterSpace': 'uiNormalized_v1',
        'cropSpace': cropSpace,
        if (cropPreset != CropPreset.free) 'cropPreset': cropPreset.name,
        'crop': {
          'left': crop.left,
          'top': crop.top,
          'right': crop.right,
          'bottom': crop.bottom
        },
        'exposure': exposure,
        'contrast': contrast,
        'saturation': saturation,
        'filter': filter
      };
  factory EditRecipe.fromJson(Map<String, dynamic> data) {
    if (data['version'] != 1 ||
        data['parameterSpace'] != 'uiNormalized_v1' ||
        data['cropSpace'] != cropSpace)
      throw const FormatException('草稿参数版本暂不支持');
    final c = data['crop'] as Map;
    return EditRecipe(
        cropPreset: data['cropPreset'] == null
            ? CropPreset.free
            : CropPreset.values.byName(data['cropPreset'] as String),
        crop: Rect.fromLTRB(
            (c['left'] as num).toDouble(),
            (c['top'] as num).toDouble(),
            (c['right'] as num).toDouble(),
            (c['bottom'] as num).toDouble()),
        exposure: (data['exposure'] as num).toDouble(),
        contrast: (data['contrast'] as num).toDouble(),
        saturation: (data['saturation'] as num).toDouble(),
        filter: data['filter'] is Map
            ? Map<String, dynamic>.from(data['filter'] as Map)
            : null);
  }
  bool same(EditRecipe other) =>
      jsonEncode(toJson()) == jsonEncode(other.toJson());
}

class EditDraft {
  EditDraft(
      {required this.workId,
      required this.requestId,
      required this.originalReference,
      required this.recipe,
      required this.updatedAt,
      Map<String, dynamic>? captureRecipe,
      this.committedAtEntry})
      : captureRecipe = captureRecipe == null
            ? null
            : CaptureRequest.snapshot(captureRecipe);
  final String workId, requestId, originalReference;
  final Map<String, dynamic>? captureRecipe;
  final EditRecipe? committedAtEntry;
  final EditRecipe recipe;
  final DateTime updatedAt;
  Map<String, dynamic> toJson() => {
        'version': 1,
        'workId': workId,
        'requestId': requestId,
        'originalReference': originalReference,
        'captureRecipe': captureRecipe,
        'committedAtEntry': committedAtEntry?.toJson(),
        'recipe': recipe.toJson(),
        'updatedAt': updatedAt.toUtc().toIso8601String(),
        'hasUnsavedChanges': false
      };
  factory EditDraft.fromJson(Map<String, dynamic> d) => EditDraft(
      workId: d['workId'] as String,
      requestId: d['requestId'] as String,
      originalReference: d['originalReference'] as String,
      recipe:
          EditRecipe.fromJson(Map<String, dynamic>.from(d['recipe'] as Map)),
      updatedAt: DateTime.parse(d['updatedAt'] as String),
      captureRecipe: (d['captureRecipe'] as Map?)?.cast<String, dynamic>(),
      committedAtEntry: d['committedAtEntry'] == null
          ? null
          : EditRecipe.fromJson(
              Map<String, dynamic>.from(d['committedAtEntry'] as Map)));
}

class EditSession {
  const EditSession(
      {required this.originalReference,
      required this.captureRecipe,
      required this.committedRecipe,
      required this.draft,
      this.warning});
  final String originalReference;
  final Map<String, dynamic>? captureRecipe;
  final EditRecipe? committedRecipe;
  final EditDraft? draft;
  final String? warning;
  EditRecipe get savedRecipe =>
      committedRecipe ?? EditRecipe(filter: captureRecipe);
  EditRecipe get initial => draft?.recipe ?? savedRecipe;
}

enum CropCorner { topLeft, topRight, bottomLeft, bottomRight }

class CropMath {
  static Rect imageRect(Size image, Size available) {
    final scale = math.min(
        available.width / image.width, available.height / image.height);
    return Rect.fromCenter(
        center: available.center(Offset.zero),
        width: image.width * scale,
        height: image.height * scale);
  }

  static double? ratio(String choice, Size image) {
    if (choice == '自由') return null;
    if (choice == '原始') return image.aspectRatio;
    final ratio = choice == '1:1'
        ? 1.0
        : choice == '4:3'
            ? 4 / 3
            : 16 / 9;
    return image.width < image.height ? 1 / ratio : ratio;
  }

  static Rect fitRatio(Rect rect, double? ratio, double imageAspect) {
    if (ratio == null) return rect;
    final normalized = ratio / imageAspect;
    final w = math.min(rect.width, rect.height * normalized),
        h = math.min(rect.height, rect.width / normalized);
    return Rect.fromCenter(center: rect.center, width: w, height: h);
  }

  static Rect move(Rect rect, Offset delta) => Rect.fromLTWH(
      (rect.left + delta.dx).clamp(0, 1 - rect.width),
      (rect.top + delta.dy).clamp(0, 1 - rect.height),
      rect.width,
      rect.height);
  static Rect resize(Rect rect, CropCorner corner, Offset point,
      {double? ratio, double imageAspect = 1}) {
    final left =
        corner == CropCorner.topLeft || corner == CropCorner.bottomLeft;
    final top = corner == CropCorner.topLeft || corner == CropCorner.topRight;
    final anchor =
        Offset(left ? rect.right : rect.left, top ? rect.bottom : rect.top);
    final maxW = left ? anchor.dx : 1 - anchor.dx,
        maxH = top ? anchor.dy : 1 - anchor.dy;
    var w = ((point.dx - anchor.dx) * (left ? -1 : 1))
        .clamp(math.min(.05, maxW), maxW);
    var h = ((point.dy - anchor.dy) * (top ? -1 : 1))
        .clamp(math.min(.05, maxH), maxH);
    if (ratio != null) {
      final r = ratio / imageAspect;
      w = math.max(w, h * r);
      w = math.min(w, math.min(maxW, maxH * r));
      h = w / r;
    }
    return Rect.fromLTWH(
        (left ? anchor.dx - w : anchor.dx).toDouble(),
        (top ? anchor.dy - h : anchor.dy).toDouble(),
        w.toDouble(),
        h.toDouble());
  }
}
