import 'dart:async';
import 'package:flutter/foundation.dart';
import 'edit_recipe.dart';
import 'editor_filter_catalog.dart';

enum EditTool { crop, exposure, contrast, saturation, filter }

class EditorController extends ChangeNotifier {
  EditorController(EditRecipe initial)
      : entry = initial,
        current = initial,
        preview = initial,
        _saved = initial {
    _rememberStrength(initial);
  }
  final EditRecipe entry;
  EditRecipe current, preview, _saved;
  EditTool tool = EditTool.crop;
  Timer? _timer;
  bool _disposed = false;
  final _strengths = <String, double>{};
  bool get dirty => !current.same(_saved);
  void select(EditTool next) {
    tool = next;
    notifyListeners();
  }

  void _rememberStrength(EditRecipe recipe) {
    final id = recipe.filter['id'];
    final strength = recipe.filter['strength'];
    if (id is String &&
        strength is num &&
        strength.isFinite &&
        strength >= 0 &&
        strength <= 1) {
      _strengths[id] = strength.toDouble();
    }
  }

  void update(EditRecipe recipe) {
    _rememberStrength(recipe);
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

  void selectFilter(EditorFilter filter) {
    update(current.copy(
        filter:
            filter.recipe(_strengths[filter.id] ?? filter.defaultStrength)));
  }

  void setFilterStrength(EditorFilter filter, double percent) {
    if (filter.id == 'original' ||
        current.filter['id'] != filter.id ||
        !percent.isFinite) return;
    update(current.copy(filter: filter.recipe(percent.clamp(0, 100) / 100)));
  }

  void setValue(double value) {
    if (!value.isFinite) return;
    value = value.clamp(-1, 1);
    update(switch (tool) {
      EditTool.exposure => current.copy(exposure: value),
      EditTool.contrast => current.copy(contrast: value),
      EditTool.saturation => current.copy(saturation: value),
      EditTool.crop || EditTool.filter => current
    });
  }

  double get value => switch (tool) {
        EditTool.exposure => current.exposure,
        EditTool.contrast => current.contrast,
        EditTool.saturation => current.saturation,
        EditTool.crop || EditTool.filter => 0
      };
  void resetCurrent() {
    if (tool == EditTool.crop) {
      update(
          current.copy(crop: EditRecipe().crop, cropPreset: CropPreset.free));
    } else if (tool == EditTool.filter) {
      selectFilter(EditorFilterCatalog.original);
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
