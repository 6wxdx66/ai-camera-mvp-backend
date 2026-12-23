import 'dart:math' as math;
import 'edit_recipe.dart';

/// Explicit boundary: no unconfirmed UI units are sent to B's LUT renderer.
class EditorRenderAdapter {
  EditorRenderAdapter({this.capabilities = const {}});
  final Map<String, dynamic> capabilities;
  bool get supportsFormalRender =>
      capabilities['supported'] == true &&
      capabilities['version'] == 2 &&
      capabilities['cropSpace'] == 'normalized_oriented';
  Map<String, dynamic> formalRequest(EditRecipe recipe) {
    if (!supportsFormalRender) throw UnsupportedError('组合渲染能力未就绪');
    return {
      'renderVersion': 2,
      'cropSpace': 'normalized_oriented',
      if (recipe.cropPreset != CropPreset.free)
        'cropPreset': recipe.cropPreset.name,
      'crop': {
        'x': recipe.crop.left,
        'y': recipe.crop.top,
        'w': recipe.crop.width,
        'h': recipe.crop.height
      },
      'recipe': recipe.filter,
      'filterId': recipe.filter['id'],
      'strength':
          recipe.filter['id'] == 'original' ? 0.0 : recipe.filter['strength'],
      'exposureEv': recipe.exposure * 2,
      'contrast': math.pow(2, recipe.contrast).toDouble(),
      'saturation': 1 + recipe.saturation,
      'warmth': 0.0
    };
  }

  static bool matchesRecipe(Map<String, dynamic> result,
      Map<String, dynamic> request, EditRecipe recipe) {
    bool matchesNumber(Object? actual, Object? expected) =>
        actual is num &&
        actual.isFinite &&
        expected is num &&
        (actual - expected).abs() <= 0.00001;

    final crop = result['crop'];
    final expectedCrop = request['crop'] as Map;
    return result['filterId'] == request['filterId'] &&
        (recipe.filter['version'] == null ||
            result['version'] == recipe.filter['version']) &&
        (recipe.filter['lutSha256'] == null ||
            result['lutSha256'] == recipe.filter['lutSha256']) &&
        ['strength', 'exposureEv', 'contrast', 'saturation', 'warmth']
            .every((key) => matchesNumber(result[key], request[key])) &&
        result['cropSpace'] == request['cropSpace'] &&
        result['cropPreset'] == request['cropPreset'] &&
        (recipe.cropPreset != CropPreset.square ||
            (result['cropWidth'] is int &&
                (result['cropWidth'] as int) > 0 &&
                result['cropWidth'] == result['cropHeight'])) &&
        crop is Map &&
        ['x', 'y', 'w', 'h']
            .every((key) => matchesNumber(crop[key], expectedCrop[key]));
  }

  /// Approximate sRGB interaction preview only. Never used to create/export JPEG.
  List<double> previewMatrix(EditRecipe recipe) {
    final gain = math.pow(2, recipe.exposure * 2).toDouble();
    final contrast = math.pow(2, recipe.contrast).toDouble();
    final saturation = 1 + recipe.saturation;
    const weights = [.2126, .7152, .0722];
    final result = <double>[];
    for (var row = 0; row < 3; row++) {
      for (var col = 0; col < 3; col++) {
        result.add(gain *
            contrast *
            ((row == col ? saturation : 0) + (1 - saturation) * weights[col]));
      }
      result.add(0);
      result.add(255 * gain * .5 * (1 - contrast));
    }
    result.addAll([0, 0, 0, 1, 0]);
    return result;
  }
}
