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
    int targetRotation = -1,
    String aspectRatio = '4:3',
  }) async {
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>('start', {
      'lens': lens,
      'targetRotation': targetRotation,
      'aspectRatio': aspectRatio,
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

  static Future<Map<String, dynamic>> getDiagnostics() async {
    final data =
        await _channel.invokeMapMethod<String, dynamic>('getDiagnostics');
    return data ?? {};
  }

  static Future<Map<String, dynamic>> setControls({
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
    if (arguments.isEmpty) return <String, dynamic>{};
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'setControls',
      arguments,
    );
    return Map<String, dynamic>.from(result ?? <dynamic, dynamic>{});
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

  static Future<List<Map<String, dynamic>>> getFilterCapabilities() async {
    final result = await _channel.invokeMethod<List<dynamic>>(
      'getFilterCapabilities',
    );
    return (result ?? <dynamic>[])
        .whereType<Map>()
        .map((item) => Map<String, dynamic>.from(item))
        .toList();
  }

  static Future<Map<String, dynamic>> getRenderCapabilities() async {
    final result =
        await _channel.invokeMethod<Map<dynamic, dynamic>>('getRenderCapabilities');
    return Map<String, dynamic>.from(result ?? <dynamic, dynamic>{});
  }

  static Future<Map<String, dynamic>> renderPhoto(
    String inputPath,
    Map<String, dynamic> recipe, {
    String? renderId,
    String? outputPath,
    Map<String, dynamic>? crop,
    double? exposureEv,
    double? contrast,
    double? saturation,
    double? warmth,
  }) async {
    final arguments = <String, dynamic>{
      'inputPath': inputPath,
      'recipe': recipe,
      if (renderId != null) 'renderId': renderId,
      if (outputPath != null) 'outputPath': outputPath,
      if (crop != null) 'crop': crop,
      if (exposureEv != null) 'exposureEv': exposureEv,
      if (contrast != null) 'contrast': contrast,
      if (saturation != null) 'saturation': saturation,
      if (warmth != null) 'warmth': warmth,
    };
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'renderPhoto',
      arguments,
    );
    return Map<String, dynamic>.from(result ?? <dynamic, dynamic>{});
  }
}
