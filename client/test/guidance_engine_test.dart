import 'package:flutter_test/flutter_test.dart';
import 'package:photo_app/guidance/composition_templates.dart';
import 'package:photo_app/guidance/guidance_engine.dart';
import 'package:photo_app/guidance/guidance_models.dart';

SubjectBox subject({
  double left = 0.27,
  double top = 0.13,
  double right = 0.73,
  double bottom = 0.71,
}) {
  return SubjectBox(left: left, top: top, right: right, bottom: bottom);
}

void main() {
  const profile = PreferenceProfile();

  test('no subject asks to find the person first', () {
    final frame = GuidanceEngine().evaluate(
      subjects: const [],
      profile: profile,
    );
    expect(frame.step, GuidanceStep.detect);
    expect(frame.autoReady, false);
  });

  test('small subject asks to move closer', () {
    final frame = GuidanceEngine().evaluate(
      subjects: [subject(top: 0.30, bottom: 0.45)],
      profile: profile,
    );
    expect(frame.step, GuidanceStep.distance);
    expect(frame.instruction.contains('靠近'), true);
  });

  test('aligned subject is ready for auto capture', () {
    final frame = GuidanceEngine().evaluate(
      subjects: [subject()],
      profile: profile,
    );
    expect(frame.step, GuidanceStep.ready);
    expect(frame.autoReady, true);
    expect(frame.progress, 1);
  });

  test('negative-space preference orders side schemes first', () {
    const p = PreferenceProfile(framing: FramingPreference.negativeSpace);
    final schemes = CompositionTemplates.ordered(p);
    expect(schemes.first.id, 'left_third');
    expect(schemes.last.id, 'center');
  });

  test('manual mode never auto captures', () {
    final frame = GuidanceEngine().evaluate(
      subjects: [subject()],
      profile: profile,
      manual: true,
    );
    expect(frame.step, GuidanceStep.manual);
    expect(frame.autoReady, false);
  });
}
