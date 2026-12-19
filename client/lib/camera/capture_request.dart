import 'dart:convert';
import 'dart:math';

class CaptureRequest {
  static final _random = Random.secure();
  static String newId() =>
      'r_${DateTime.now().microsecondsSinceEpoch.toRadixString(16)}_'
      '${List.generate(12, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
  static Map<String, dynamic> snapshot(Map<String, dynamic> values) =>
      _freeze(jsonDecode(jsonEncode(values))) as Map<String, dynamic>;
  static dynamic _freeze(dynamic value) {
    if (value is Map)
      return Map<String, dynamic>.unmodifiable(
          value.map((k, v) => MapEntry(k as String, _freeze(v))));
    if (value is List) return List<dynamic>.unmodifiable(value.map(_freeze));
    return value;
  }
}
