import 'dart:async';

import 'package:flutter/services.dart';

/// Flutter 与 Android CameraX 原生层的桥。
///
/// 只在 Android 上使用；iOS/桌面端不要调用。
class CameraBridge {
  static const MethodChannel _channel = MethodChannel('guangji/camera');
  static const EventChannel _events = EventChannel('guangji/camera/events');

  static Stream<Map<String, dynamic>> get events => _events
      .receiveBroadcastStream()
      .map((event) => Map<String, dynamic>.from(event as Map));

  static Future<Map<String, dynamic>> start({
    String lens = 'back',
    int targetRotation = 0,
  }) async {
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>('start', {
      'lens': lens,
      'targetRotation': targetRotation,
    });
    return Map<String, dynamic>.from(result ?? <dynamic, dynamic>{});
  }

  static Future<void> stop() async {
    await _channel.invokeMethod<void>('stop');
  }

  static Future<Map<String, dynamic>> capture(String requestId) async {
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'capture',
      {'requestId': requestId},
    );
    return Map<String, dynamic>.from(result ?? <dynamic, dynamic>{});
  }

  static Future<void> setControls({
    double? zoom,
    int? exposure,
    String? flash,
    double? focusX,
    double? focusY,
  }) async {
    final arguments = <String, dynamic>{};
    if (zoom != null) arguments['zoom'] = zoom;
    if (exposure != null) arguments['exposure'] = exposure;
    if (flash != null) arguments['flash'] = flash;
    if (focusX != null) arguments['focusX'] = focusX;
    if (focusY != null) arguments['focusY'] = focusY;
    if (arguments.isEmpty) return;
    await _channel.invokeMethod<void>('setControls', arguments);
  }

  static Future<Map<String, dynamic>> setFilter(
    Map<String, dynamic> recipe,
  ) async {
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'setFilter',
      recipe,
    );
    return Map<String, dynamic>.from(result ?? <dynamic, dynamic>{});
  }

  static Future<Map<String, dynamic>> renderPhoto(
    String inputPath,
    Map<String, dynamic> recipe,
  ) async {
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'renderPhoto',
      {'inputPath': inputPath, 'recipe': recipe},
    );
    return Map<String, dynamic>.from(result ?? <dynamic, dynamic>{});
  }
}
