import 'dart:async';

import 'package:flutter/services.dart';

/// Flutter 与 Android CameraX 原生层的桥。
///
/// 只在 Android 上使用；iOS/桌面端不要调用。
class CameraBridge {
  static const MethodChannel _channel = MethodChannel('guangji/camera');
  static const EventChannel _events = EventChannel('guangji/camera/events');

  static Future<bool> claimStartupRenderCleanup() async =>
      await _channel.invokeMethod<bool>('claimStartupRenderCleanup') ?? false;

  static Future<void> finishStartupRenderCleanup() =>
      _channel.invokeMethod<void>('finishStartupRenderCleanup');

  static Stream<Object?> get events => _events.receiveBroadcastStream();

  static Future<Map<String, dynamic>> captureVisionCalibration(
      String sessionId, int geometryId) async {
    return (await _channel
            .invokeMapMethod<String, dynamic>('captureVisionCalibration', {
          'sessionId': sessionId,
          'geometryId': geometryId,
        })) ??
        (throw StateError('Calibration frame unavailable'));
  }

  static Future<bool> validateVisionCalibration(
      String sessionId, int geometryId, int displayRotationDegrees) async {
    return await _channel.invokeMethod<bool>('validateVisionCalibration', {
          'sessionId': sessionId,
          'geometryId': geometryId,
          'displayRotationDegrees': displayRotationDegrees,
        }) ==
        true;
  }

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

  static Future<Map<String, dynamic>> setFilter(Map<String, dynamic> recipe,
      {String? requestId}) async {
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

  static Future<Map<String, dynamic>> exportPhoto(String requestId, String path,
      {String? kind}) async {
    final data = await _channel.invokeMapMethod<String, dynamic>('exportPhoto',
        {'requestId': requestId, 'path': path, if (kind != null) 'kind': kind});
    return data ?? {};
  }

  static Future<String> createThumbnail(String inputPath, String key) async {
    final path = await _channel.invokeMethod<String>(
        'createThumbnail', {'inputPath': inputPath, 'key': key});
    if (path == null) throw StateError('缩略图生成失败');
    return path;
  }

  static Future<Map<String, dynamic>> getRenderCapabilities() async =>
      await _channel
          .invokeMapMethod<String, dynamic>('getRenderCapabilities') ??
      {};
  static Future<Map<String, dynamic>> renderCombined(
          Map<String, dynamic> request) async =>
      await _channel.invokeMapMethod<String, dynamic>('renderPhoto', request) ??
      {};

  static Future<Map<String, dynamic>> renderPhoto(
      String inputPath, Map<String, dynamic> recipe,
      {String? requestId}) async {
    final result = await _channel.invokeMethod<Map<dynamic, dynamic>>(
      'renderPhoto',
      {'inputPath': inputPath, 'recipe': recipe, 'requestId': requestId},
    );
    return Map<String, dynamic>.from(result ?? <dynamic, dynamic>{});
  }
}
