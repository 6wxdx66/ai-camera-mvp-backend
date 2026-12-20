import 'dart:async';
import 'package:flutter/foundation.dart';
import 'edit_recipe.dart';

enum EditTool { crop, exposure, contrast, saturation }

class EditorController extends ChangeNotifier {
  EditorController(EditRecipe initial)
      : entry = initial,
        current = initial,
        preview = initial,
        _saved = initial;
  final EditRecipe entry;
  EditRecipe current, preview, _saved;
  EditTool tool = EditTool.crop;
  Timer? _timer;
  bool _disposed = false;
  bool get dirty => !current.same(_saved);
  void select(EditTool next) {
    tool = next;
    notifyListeners();
  }

  void update(EditRecipe recipe) {
    current = recipe;
    notifyListeners();
    _timer ??= Timer(const Duration(milliseconds: 32), () {
      _timer = null;
      if (!_disposed) {
        preview = current;
        notifyListeners();
      }
    });
  }

  void setValue(double value) {
    if (!value.isFinite) return;
    value = value.clamp(-1, 1);
    update(switch (tool) {
      EditTool.exposure => current.copy(exposure: value),
      EditTool.contrast => current.copy(contrast: value),
      EditTool.saturation => current.copy(saturation: value),
      EditTool.crop => current
    });
  }

  double get value => switch (tool) {
        EditTool.exposure => current.exposure,
        EditTool.contrast => current.contrast,
        EditTool.saturation => current.saturation,
        EditTool.crop => 0
      };
  void resetCurrent() {
    if (tool == EditTool.crop) {
      update(current.copy(crop: EditRecipe().crop));
    } else {
      setValue(0);
    }
  }

  void restoreEntry() => update(entry);
  void restoreOriginal() => update(EditRecipe());
  void saved() {
    _saved = current;
    notifyListeners();
  }

  @override
  void dispose() {
    _disposed = true;
    _timer?.cancel();
    super.dispose();
  }
}
