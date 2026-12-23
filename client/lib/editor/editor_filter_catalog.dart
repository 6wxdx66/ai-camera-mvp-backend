import 'dart:convert';

import 'package:flutter/services.dart';

class EditorFilter {
  const EditorFilter(this.id, this.name, this.thumbnail, this.version,
      this.defaultStrength, this.lutSha256);

  final String id, name, thumbnail;
  final int version;
  final double defaultStrength;
  final String? lutSha256;

  Map<String, dynamic> recipe(double strength) => {
        'id': id,
        'version': version,
        'strength': id == 'original' ? 0.0 : strength,
        if (lutSha256 != null) 'lutSha256': lutSha256,
      };
}

class EditorFilterCatalog {
  const EditorFilterCatalog(this.filters);

  final List<EditorFilter> filters;
  static const original = EditorFilter(
      'original', '原色', 'assets/filters/neutral_thumbnail.png', 1, 0, null);

  static Future<EditorFilterCatalog> load() async {
    final json =
        jsonDecode(await rootBundle.loadString('assets/filters/filters.json'))
            as Map;
    return EditorFilterCatalog([
      for (final item in json['filters'] as List)
        if (item['ready'] == true)
          EditorFilter(
              item['id'] as String,
              item['name'] as String,
              item['thumbnail'] as String,
              item['version'] as int,
              (item['defaultStrength'] as num).toDouble(),
              item['lutSha256'] as String?),
    ]);
  }

  EditorFilter? find(Object? id) {
    for (final filter in filters) {
      if (filter.id == id) return filter;
    }
    return null;
  }

  /// An unsupported resource keeps its original identity until explicitly replaced.
  /// Incomplete historical settings have no reproducible effect and use original.
  Map<String, dynamic> resolve(Map<String, dynamic> recipe) {
    if (recipe['id'] == null || recipe['id'] == '') return original.recipe(0);
    final filter = find(recipe['id']);
    if (filter == null ||
        (recipe['version'] != null && recipe['version'] != filter.version) ||
        (recipe['lutSha256'] != null &&
            recipe['lutSha256'] != '' &&
            recipe['lutSha256'] != filter.lutSha256)) {
      return recipe;
    }
    final strength = recipe['strength'];
    if (filter.id == 'original') return original.recipe(0);
    if (strength is! num ||
        !strength.isFinite ||
        strength < 0 ||
        strength > 1) {
      return original.recipe(0);
    }
    return filter.recipe(strength.toDouble());
  }

  bool supports(Map<String, dynamic> recipe) {
    final filter = find(recipe['id']);
    return filter != null &&
        recipe['version'] == filter.version &&
        recipe['lutSha256'] == filter.lutSha256;
  }
}
