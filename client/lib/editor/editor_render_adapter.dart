import 'dart:math' as math;
import 'edit_recipe.dart';

/// Explicit boundary: no unconfirmed UI units are sent to B's LUT renderer.
class EditorRenderAdapter {
  bool get supportsFormalRender => false;
  Map<String, dynamic> formalRequest(EditRecipe recipe) =>
      throw UnsupportedError('裁剪与调色正式渲染协议尚待确认');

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
