import '../native/camera_bridge.dart';

class CameraControls {
  Map<String, dynamic> capabilities = {};
  String lens = 'back';
  String aspectRatio = '4:3';
  String flash = 'off';
  double zoom = 1;
  int exposure = 0;
  bool busy = false;
  bool get hasFlash => capabilities['hasFlash'] == true;
  double get minZoom => (capabilities['minZoom'] as num? ?? 1).toDouble();
  double get maxZoom => (capabilities['maxZoom'] as num? ?? 1).toDouble();
  int get minExposure => (capabilities['exposureMin'] as num? ?? 0).toInt();
  int get maxExposure => (capabilities['exposureMax'] as num? ?? 0).toInt();
  void reset(Map<String, dynamic> values) {
    capabilities = values;
    flash = 'off';
    zoom = 1.0.clamp(minZoom, maxZoom).toDouble();
    exposure = 0.clamp(minExposure, maxExposure);
  }

  Future<void> apply(
      {double? newZoom,
      int? newExposure,
      String? newFlash,
      void Function(Map<String, dynamic>)? onAcknowledged}) async {
    if (busy) return;
    busy = true;
    try {
      final z = (newZoom ?? zoom).clamp(minZoom, maxZoom).toDouble();
      final e = (newExposure ?? exposure).clamp(minExposure, maxExposure);
      final f = hasFlash ? (newFlash ?? flash) : 'off';
      final response =
          await CameraBridge.setControls(zoom: z, exposure: e, flash: f);
      zoom = z;
      exposure = e;
      flash = f;
      onAcknowledged?.call(response);
    } finally {
      busy = false;
    }
  }

  Future<void> switchLens() async {
    if (busy) return;
    busy = true;
    final oldLens = lens;
    try {
      await CameraBridge.stop();
      final next = lens == 'back' ? 'front' : 'back';
      final values =
          await CameraBridge.start(lens: next, aspectRatio: aspectRatio);
      lens = next;
      reset(values);
    } catch (_) {
      // The old session was stopped: rebind it before restoring its controls.
      await CameraBridge.stop();
      final values =
          await CameraBridge.start(lens: oldLens, aspectRatio: aspectRatio);
      capabilities = values;
      await CameraBridge.setControls(
          zoom: zoom, exposure: exposure, flash: flash);
      rethrow;
    } finally {
      busy = false;
    }
  }
}
