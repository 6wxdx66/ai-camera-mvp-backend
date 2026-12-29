import 'package:flutter_test/flutter_test.dart';
import 'package:photo_app/vision/vision_timeline.dart';

void main() {
  test('critical transitions and long gaps survive ordinary ring eviction', () {
    var ms = 0;
    final trace =
        VisionTimeline(elapsed: () => Duration(milliseconds: ms), capacity: 2);
    trace.sessionStarted();
    trace.note('poseValidity', 'partialBody');
    trace.note('poseValidity', 'fullBodyCandidate');
    void guidance(bool confirmed) {
      trace.note('guidanceEligibility', 'observed', details: {
        'guidanceEligibility': {
          'position': {'state': confirmed ? 'confirmed' : 'pending'},
          'fullBody': {'state': confirmed ? 'confirmed' : 'pending'},
        },
      });
    }

    guidance(true);
    trace.projection(true, 'drawable');
    ms = 100;
    trace.projection(false, 'timer');
    guidance(false);
    ms = 600;
    trace.projection(false, 'expiredOnArrival');
    ms = 1200;
    trace.projection(true, 'drawable');
    for (var i = 0; i < 300; i++) {
      ms += 150;
      trace.note('result', 'person');
    }
    final export = trace.export();
    expect((export['events'] as List).length, 2);
    final critical = export['critical'] as Map;
    final events = (critical['events'] as List).cast<Map>();
    expect(events.map((e) => e['eventType']), [
      'boundary',
      'poseValidity',
      'guidanceEligibility',
      'guidanceEligibility',
      'continuousGapEnded',
    ]);
    expect(events.last['startMs'], 100);
    expect(events.last['endMs'], 1200);
    expect(events.last['reasonDurationMs'],
        {'timer': 500, 'expiredOnArrival': 600});
    expect(critical['overwritten'], 0);
  });

  test('critical evidence has separate bounded coverage and resets by round',
      () {
    var ms = 0;
    final trace = VisionTimeline(
        elapsed: () => Duration(milliseconds: ms), criticalCapacity: 2);
    for (final reason in ['start', 'zoom', 'background']) {
      trace.boundary(reason);
      ms += 100;
    }
    final critical = trace.export()['critical'] as Map;
    expect(critical['overwritten'], 1);
    expect(critical['coverage'],
        {'fromMs': 100, 'throughMs': 200, 'copiedAtMs': 300});
    trace.reset();
    final reset = trace.export()['critical'] as Map;
    expect(reset['overwritten'], 0);
    expect((reset['events'] as List).single['reason'], 'manualStart');
  });

  test('no-person dwell ends when a subject returns but cannot be painted', () {
    var ms = 0;
    final trace = VisionTimeline(elapsed: () => Duration(milliseconds: ms));
    trace.projection(true, 'drawable');
    ms = 100;
    trace.projection(false, 'noPerson');
    ms = 600;
    trace.projection(false, 'noPerson');
    ms = 1100;
    trace.projection(false, 'noDrawablePrimitives');
    ms = 3100;
    trace.projection(true, 'drawable');
    final segments = (trace.export()['events'] as List)
        .where((event) => event['eventType'] == 'gapEnded')
        .map((event) => [event['trigger'], event['startMs'], event['endMs']]);
    expect(segments, [
      ['noPerson', 100, 1100],
      ['noDrawablePrimitives', 1100, 3100],
    ]);
    final continuous = trace.export()['continuousGaps'] as Map;
    expect(continuous['raw.recovered'], {
      'count': 1,
      'maxMs': 3000,
      'over500Ms': 1,
      'over1000Ms': 1,
      'over2000Ms': 1,
      'totalMs': 3000,
    });
  });

  test('successive reasons partition one interval, copies do not close it', () {
    var ms = 0;
    final trace = VisionTimeline(elapsed: () => Duration(milliseconds: ms));
    trace.projection(true, 'drawable');
    for (final (at, reason) in [
      (0, 'noDrawablePrimitives'),
      (200, 'noPerson'),
      (400, 'inferenceFailed'),
      (600, 'noPerson'),
      (800, 'timer'),
      (1000, 'noPerson'),
      (1000, 'projectionUnavailable'),
      (1000, 'noPerson'),
    ]) {
      ms = at;
      trace.projection(false, reason);
    }
    trace.note('discard', 'oldGeometry', retained: false);
    final first = trace.export();
    ms = 1500;
    final second = trace.export();
    expect(first['events'], second['events']);
    expect((second['openGap'] as Map)['durationMs'], 500);
    expect((second['openContinuousGap'] as Map)['durationMs'], 1500);
    trace.projection(true, 'drawable');
    final done = trace.export();
    final parts = (done['events'] as List)
        .where((e) => e['eventType'] == 'gapEnded')
        .toList();
    expect(parts.map((e) => e['trigger']), [
      'noDrawablePrimitives',
      'noPerson',
      'inferenceFailed',
      'noPerson',
      'timer',
      'noPerson',
    ]);
    expect(parts.map((e) => e['durationMs']), [200, 200, 200, 200, 200, 500]);
    for (var i = 1; i < parts.length; i++) {
      expect(parts[i]['startMs'], parts[i - 1]['endMs']);
    }
    expect((done['continuousGaps'] as Map)['raw.recovered']['totalMs'], 1500);
  });

  test('strict thresholds survive eviction and a later unrelated session', () {
    var ms = 0;
    final trace =
        VisionTimeline(elapsed: () => Duration(milliseconds: ms), capacity: 3);
    trace.sessionStarted();
    trace.projection(true, 'drawable');
    trace.note('discard', 'expiredOnArrival', retained: true);
    expect(trace.export()['openContinuousGap'], isNull);
    for (final duration in [500, 501, 1000, 1001, 2000, 2001]) {
      trace.projection(false, 'timer');
      ms += duration;
      trace.projection(true, 'drawable');
    }
    trace.projection(false, 'noPerson');
    ms += 6000;
    trace.sessionStarted();
    final boundaryEvents = (trace.export()['events'] as List).cast<Map>();
    expect(
        boundaryEvents.firstWhere(
            (e) => e['eventType'] == 'continuousGapEnded')['session'],
        1);
    trace.projection(false, 'sessionConfirmed');
    ms += 3000;
    trace.projection(true, 'drawable');
    trace.suspend('overlayDisabled');
    expect(trace.export()['openContinuousGap'], isNull);
    final data = trace.export();
    expect(data['hasOverwritten'], true);
    expect((data['continuousGaps'] as Map)['raw.recovered'], {
      'count': 6,
      'maxMs': 2001,
      'over500Ms': 5,
      'over1000Ms': 3,
      'over2000Ms': 1,
      'totalMs': 7003,
    });
    expect(
        (data['segmentDurationMs'] as Map)['raw.noPerson.interrupted'], 6000);
    expect((data['continuousGaps'] as Map)['raw.interrupted']['maxMs'], 6000);
  });
  test('ring evicts old observations and counts sampled ordinary frames', () {
    var time = Duration.zero;
    final trace = VisionTimeline(elapsed: () => time, capacity: 3);
    for (final ms in [0, 100, 200, 400, 800, 1200]) {
      time = Duration(milliseconds: ms);
      trace.note('result', 'person', ordinary: true);
    }
    final data = trace.export();
    expect(data['overwritten'], 1);
    expect(data['hasOverwritten'], true);
    expect(data['summarized'], 2);
    expect((data['counts'] as Map)['result.person'], 6);
    expect((data['events'] as List).map((e) => e['tMs']), [400, 800, 1200]);
    expect((data['coverage'] as Map)['fromMs'], 400);
  });

  test('paint loss times a gap and mode, session and background are separate',
      () {
    var time = Duration.zero;
    final trace = VisionTimeline(elapsed: () => time);
    void at(int ms) => time = Duration(milliseconds: ms);
    trace.sessionStarted();
    trace.projection(true, 'drawable');
    at(100);
    trace.projection(false, 'timer');
    at(2400);
    expect((trace.export()['openGap'] as Map)['durationMs'], 2300);
    trace.projection(true, 'drawable');
    expect(trace.export()['openGap'], isNull);
    final summary = trace.export()['gaps'] as Map;
    expect(summary['raw.timer.recovered'], {
      'count': 1,
      'maxMs': 2300,
      'over500Ms': 1,
      'over1000Ms': 1,
      'over2000Ms': 1,
    });
    trace.suspend('overlayDisabled');
    at(4000);
    expect(trace.export()['openGap'], isNull);
    trace.mode = 'stable';
    trace.projection(true, 'drawable');
    at(4501);
    trace.projection(false, 'noPerson');
    at(5500);
    trace.boundary('lensSwitch');
    trace.sessionStarted();
    trace.boundary('background');
    at(9000);
    trace.boundary('foreground');
    trace.projection(true, 'drawable');
    final after = trace.export()['gaps'] as Map;
    expect(after['stable.noPerson.interrupted']['maxMs'], 999);
    expect(after['stable.noPerson.recovered'], isNull);
    expect(trace.export()['openGap'], isNull);
  });

  test('opening a new diagnostic round never extends a previous gap', () {
    var time = Duration.zero;
    final trace = VisionTimeline(elapsed: () => time);
    trace.sessionStarted();
    trace.projection(true, 'drawable');
    time = const Duration(seconds: 1);
    trace.projection(false, 'noDrawablePrimitives');
    time = const Duration(seconds: 2);
    trace.reset();
    expect(trace.nowMs, 0);
    expect(trace.round, 2);
    expect(trace.export()['openGap'], isNull);
    expect(trace.export()['openContinuousGap'], isNull);
    expect((trace.export()['events'] as List).single['session'], 1);
  });
}
