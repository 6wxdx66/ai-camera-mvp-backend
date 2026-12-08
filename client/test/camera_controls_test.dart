import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:photo_app/camera/camera_controls.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  test('rear/front flash, range boundaries and failed switch rollback',
      () async {
    final calls = <MethodCall>[];
    var failFront = false;
    final back = <String, dynamic>{
      'hasFlash': true,
      'minZoom': 1.0,
      'maxZoom': 4.0,
      'exposureMin': -2,
      'exposureMax': 2
    };
    final front = <String, dynamic>{
      'hasFlash': false,
      'minZoom': 1.0,
      'maxZoom': 2.0,
      'exposureMin': 0,
      'exposureMax': 0
    };
    TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger
        .setMockMethodCallHandler(const MethodChannel('guangji/camera'),
            (call) async {
      calls.add(call);
      if (call.method == 'start') {
        if (call.arguments['lens'] == 'front') {
          if (failFront) throw PlatformException(code: 'CAMERA_START_FAILED');
          return front;
        }
        return back;
      }
      return null;
    });
    final controls = CameraControls()..reset(back);
    expect(controls.hasFlash, isTrue);
    await controls.apply(newFlash: 'on', newZoom: 99, newExposure: -99);
    expect(controls.flash, 'on');
    expect(controls.zoom, 4);
    expect(controls.exposure, -2);
    await controls.apply(newZoom: -99, newExposure: 99);
    expect(controls.zoom, 1);
    expect(controls.exposure, 2);
    await controls.switchLens();
    expect(controls.hasFlash, isFalse);
    expect(controls.lens, 'front');
    await controls.apply(newFlash: 'on');
    expect(controls.flash, 'off');
    await controls.switchLens();
    await controls.apply(newZoom: 3, newExposure: 1, newFlash: 'on');
    failFront = true;
    await expectLater(controls.switchLens(), throwsA(isA<PlatformException>()));
    expect(controls.lens, 'back');
    expect(controls.zoom, 3);
    expect(controls.exposure, 1);
    expect(controls.flash, 'on');
    expect(controls.busy, isFalse);
    expect(calls.last.arguments, {'zoom': 3.0, 'exposure': 1, 'flash': 'on'});
  });
}
