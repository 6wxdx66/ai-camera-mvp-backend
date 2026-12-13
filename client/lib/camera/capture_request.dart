import 'dart:convert';
import 'dart:math';

class CaptureRequest {
  static final _random = Random.secure();
  static String newId() =>
      'r_${DateTime.now().microsecondsSinceEpoch.toRadixString(16)}_'
      '${List.generate(12, (_) => _random.nextInt(256).toRadixString(16).padLeft(2, '0')).join()}';
  static Map<String, dynamic> snapshot(Map<String, dynamic> values) =>
      (jsonDecode(jsonEncode(values)) as Map).cast<String, dynamic>();
}
