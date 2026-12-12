import 'dart:convert';

import 'package:shared_preferences/shared_preferences.dart';

import 'guidance_models.dart';

/// 偏好只存本地，不上传服务器。
/// 第一版只存两个标签：半身/全身、居中/留白。
class PreferenceStore {
  static const _key = 'guangji_guidance_preference_v1';

  Future<PreferenceProfile> load() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      final raw = prefs.getString(_key);
      if (raw == null || raw.isEmpty) return const PreferenceProfile();
      final map = jsonDecode(raw) as Map<String, dynamic>;
      return PreferenceProfile.fromMap(map);
    } catch (_) {
      return const PreferenceProfile();
    }
  }

  Future<void> save(PreferenceProfile profile) async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.setString(_key, jsonEncode(profile.toMap()));
    } catch (_) {
      // 偏好存储失败不阻断拍照。
    }
  }

  Future<void> clear() async {
    try {
      final prefs = await SharedPreferences.getInstance();
      await prefs.remove(_key);
    } catch (_) {}
  }
}
