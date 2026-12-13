import 'package:flutter_test/flutter_test.dart';
import 'package:photo_app/camera/capture_request.dart';

void main() {
  test('rapid captures have unique filesystem-safe IDs and frozen contexts',
      () {
    final ids = List.generate(2000, (_) => CaptureRequest.newId());
    expect(ids.toSet(), hasLength(2000));
    expect(
        ids.every(
            (id) => id.length < 64 && RegExp(r'^[a-zA-Z0-9_]+$').hasMatch(id)),
        isTrue);
    final taps = <Map<String, dynamic>>[
      {'x': 12, 'aspectRatio': '4:3'}
    ];
    final snapshot =
        CaptureRequest.snapshot({'sessionId': 'old', 'calibrationTaps': taps});
    taps.first['x'] = 99;
    taps.clear();
    expect(snapshot['calibrationTaps'], [
      {'x': 12, 'aspectRatio': '4:3'}
    ]);
  });
}
