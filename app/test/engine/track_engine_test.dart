import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:paceon/core/sport.dart';
import 'package:paceon/features/record/engine/geo.dart';
import 'package:paceon/features/record/engine/track.dart';
import 'package:paceon/features/record/engine/track_engine.dart';

const t0 = 1766500000000;
const lat0 = -1.2921, lng0 = 36.8219;
final metresPerDeg = earthRadiusM * math.pi / 180 * math.cos(lat0 * math.pi / 180);

Fix fix(
  int second,
  double metres, {
  double acc = 6,
  double? speed,
  double? alt,
  int offsetMs = 0,
  bool mocked = false,
}) => Fix(
  timeMs: t0 + second * 1000 + offsetMs,
  lat: lat0,
  lng: lng0 + metres / metresPerDeg,
  accuracy: acc,
  speed: speed,
  altitude: alt,
  mocked: mocked,
);

extension on TrackEngine {
  FixOutcome feed(int second, double metres, {double acc = 6, double? speed, double? alt}) =>
      onFix(fix(second, metres, acc: acc, speed: speed, alt: alt), t0 + second * 1000);
}

void main() {
  test('steady run: distance, time and pace', () {
    final e = TrackEngine(Sport.run)..start(t0);
    for (var s = 0; s <= 1000; s++) {
      e.feed(s, s * 3.0, speed: 3);
    }
    expect(e.distance, closeTo(3000, 5));
    expect(e.activeMs(t0 + 1000000), 1000000);
    expect(e.averageSpeed(t0 + 1000000), closeTo(3, 0.01));
    expect(e.currentSpeed(t0 + 1000000), closeTo(3, 0.01));
  });

  test('realistic noise does not inflate a run by more than 3%', () {
    final r = math.Random(7);
    final e = TrackEngine(Sport.run)..start(t0);
    var east = 0.0, north = 0.0;
    for (var s = 0; s <= 1800; s++) {
      // GPS error wanders; it is not independent from one second to the next.
      east = east * 0.95 + (r.nextDouble() - .5) * 1.6;
      north = north * 0.95 + (r.nextDouble() - .5) * 1.6;
      final f = fix(s, s * 3.0 + east, speed: 3);
      e.onFix(Fix(timeMs: f.timeMs, lat: f.lat + north / 111195, lng: f.lng, accuracy: 6, speed: 3), f.timeMs);
    }
    expect(e.distance / 5400, inInclusiveRange(0.99, 1.03));
  });

  test('standing still adds almost nothing', () {
    final r = math.Random(3);
    final e = TrackEngine(Sport.walk)..start(t0);
    for (var s = 0; s <= 1200; s++) {
      e.feed(s, (r.nextDouble() - .5) * 8, speed: 0.1);
    }
    expect(e.distance, lessThan(15));
    expect(e.currentSpeed(t0 + 1200000), 0);
  });

  test('inaccurate, stale and impossible readings are dropped', () {
    final e = TrackEngine(Sport.run)..start(t0);
    expect(e.feed(0, 0), FixOutcome.accepted);
    expect(e.feed(5, 15, acc: 80), FixOutcome.weak);
    expect(e.feed(6, 900), FixOutcome.jump);
    expect(e.feed(10, 30), FixOutcome.accepted);
    expect(e.onFix(fix(8, 24), t0 + 11000), FixOutcome.stale);
    expect(e.distance, closeTo(30, 0.1));
  });

  test('a wrong starting position is abandoned, not counted', () {
    final e = TrackEngine(Sport.run)..start(t0);
    e.feed(0, 5000);
    for (var s = 1; s <= 30; s++) {
      e.feed(s, s * 3.0);
    }
    expect(e.segment, 1);
    expect(e.distance, inInclusiveRange(60, 90));
  });

  test('distance across a signal gap is not invented', () {
    final e = TrackEngine(Sport.run)..start(t0);
    for (var s = 0; s <= 100; s += 2) {
      e.feed(s, s * 3.0);
    }
    for (var s = 300; s <= 400; s += 2) {
      e.feed(s, s * 3.0);
    }
    expect(e.distance, closeTo(600, 5));
    expect(e.points.map((p) => p.segment).toSet(), {0, 1});
  });

  test('waiting at a crossing is not a signal gap', () {
    final e = TrackEngine(Sport.run)..start(t0);
    e.feed(0, 0);
    e.feed(5, 15);
    for (var s = 6; s < 120; s++) {
      e.feed(s, 15, speed: 0);
    }
    expect(e.feed(122, 25, speed: 3), FixOutcome.accepted);
    expect(e.segment, 0);
  });

  test('pause stops the clock and moving while paused does not count', () {
    final e = TrackEngine(Sport.run)..start(t0);
    e.feed(0, 0);
    e.feed(10, 30);
    e.pause(t0 + 10000);
    expect(e.feed(60, 500), FixOutcome.notRecording);
    expect(e.activeMs(t0 + 300000), 10000);
    e.resume(t0 + 300000);
    expect(e.onFix(fix(290, 480), t0 + 300500), FixOutcome.stale, reason: 'reading from before resume');
    e.feed(301, 500);
    e.feed(311, 530);
    e.finish(t0 + 311000);
    expect(e.distance, closeTo(60, 0.1));
    expect(e.activeMs(t0 + 999000), 21000);
    expect(e.points.map((p) => p.segment), [0, 0, 1, 1]);
  });

  test('a phone clock five minutes off still records', () {
    final e = TrackEngine(Sport.run)..onFix(fix(-2, 0, offsetMs: 300000), t0 - 2000);
    e.start(t0);
    for (var s = 0; s <= 20; s += 2) {
      e.onFix(fix(s, s * 3.0, offsetMs: 300000), t0 + s * 1000);
    }
    expect(e.points.first.timeMs, t0);
    expect(e.distance, closeTo(60, 0.1));
  });

  test('readings delivered late in one batch keep their own times', () {
    final e = TrackEngine(Sport.run)..start(t0);
    e.feed(0, 0);
    for (var s = 5; s <= 30; s += 5) {
      e.onFix(fix(s, s * 3.0), t0 + 31000);
    }
    expect(e.distance, closeTo(90, 0.1));
    expect(e.points.last.timeMs, t0 + 30000);
  });

  test('restoring after a crash keeps the totals and starts a new segment', () {
    final a = TrackEngine(Sport.hike)..start(t0);
    for (var s = 0; s <= 100; s += 5) {
      a.feed(s, s * 1.2);
    }
    final b = TrackEngine.restore(
      sport: Sport.hike,
      startedMs: t0,
      activeMs: 100000,
      segment: a.segment,
      points: a.points,
    );
    expect(b.distance, a.distance);
    expect(b.phase, RecordPhase.paused);
    b.resume(t0 + 900000);
    b.feed(901, 3000);
    expect(b.distance, a.distance);
    expect(b.points.last.segment, 1);
  });

  test('mock locations are flagged, signal quality is reported', () {
    final e = TrackEngine(Sport.run);
    expect(e.signal(t0), Signal.searching);
    e.start(t0);
    e.onFix(fix(0, 0, mocked: true), t0);
    expect(e.mocked, isTrue);
    expect(e.signal(t0), Signal.good);
    expect(e.signal(t0 + 11000), Signal.searching);
  });

  test('climb ignores noise and counts a hill', () {
    final flat = [
      for (var i = 0; i < 200; i++)
        TrackPoint(
          segment: 0,
          timeMs: t0 + i * 1000,
          lat: lat0,
          lng: lng0 + i * 1e-5,
          accuracy: 5,
          altitude: 1600 + (i.isEven ? 1.5 : -1.5),
        ),
    ];
    expect(TrackSummary.of(flat).elevationGain, 0);
    final hill = [
      for (var i = 0; i < 200; i++)
        TrackPoint(
          segment: 0,
          timeMs: t0 + i * 1000,
          lat: lat0,
          lng: lng0 + i * 1e-5,
          accuracy: 5,
          altitude: 1600 + i * .3,
        ),
    ];
    expect(TrackSummary.of(hill).elevationGain, inInclusiveRange(54, 60));
  });

  test('polylines survive a round trip', () {
    const known = '_p~iF~ps|U_ulLnnqC_mqNvxq`@';
    final p = decodePolyline(known);
    expect(p.first.lat, closeTo(38.5, 1e-9));
    expect(p.last.lng, closeTo(-126.453, 1e-9));
    expect(encodePolyline(p), known);
  });

  test('a wrong altitude is not climb, live or saved', () {
    final e = TrackEngine(Sport.walk)..start(t0);
    for (var s = 0; s <= 400; s++) {
      // Bad at the very start, many times in the middle, and twice just after a pause.
      if (s == 200) e.pause(t0 + s * 1000);
      if (s == 230) e.resume(t0 + s * 1000);
      final bad = s == 0 || (s >= 100 && s < 160) || (s >= 230 && s <= 237);
      e.feed(s, s * 1.5, speed: 1.5, alt: bad ? 3 : 2090);
    }
    expect(e.points.where((p) => p.altitude == 3).length, greaterThanOrEqualTo(12));
    expect(e.elevationGain, 0);
    final saved = TrackSummary.of(e.points);
    expect(saved.elevationGain, 0);
    expect(saved.profile.map((p) => p.altitude).toSet(), {2090});
  });

  test('a real change of height across a pause is kept, and hills are untouched', () {
    final e = TrackEngine(Sport.hike)..start(t0);
    for (var s = 0; s <= 1200; s++) {
      if (s == 600) e.pause(t0 + s * 1000);
      if (s == 610) e.resume(t0 + s * 1000);
      e.feed(s, s * 1.5, speed: 1.5, alt: s < 605 ? 1600 + s * .3 : 2400 + s * .3); // a cable car
    }
    expect(cleanAltitudes(e.points), [for (final p in e.points) p.altitude]);
    expect(e.elevationGain, inInclusiveRange(340, 360), reason: 'the ride up is not climbed');
  });

  test('live climb equals the saved figure', () {
    final e = TrackEngine(Sport.run)..start(t0);
    for (var s = 0; s <= 900; s++) {
      e.feed(s, s * 3.0, speed: 3, alt: 1600 + 40 * math.sin(s / 70) + (s % 97 == 0 ? -900 : 0));
      if (s % 150 == 10) expect(e.elevationGain, closeTo(TrackSummary.of(e.points).elevationGain!, 1e-9));
    }
    expect(e.elevationGain, inInclusiveRange(140, 260));
  });

  group('auto-pause', () {
    TrackEngine walk(int seconds, {bool on = true}) {
      final e = TrackEngine(Sport.walk)..setAutoPause(on, t0);
      e.start(t0);
      for (var s = 0; s <= seconds; s++) {
        e.feed(s, s * 1.5, speed: 1.5);
      }
      return e;
    }

    test('takes the whole stop off the clock and counts the first steps', () {
      final e = walk(100);
      for (var s = 101; s <= 160; s++) {
        e.feed(s, 150 + (s.isEven ? .4 : -.4), speed: 0);
        expect(e.autoPaused, s >= 107, reason: 'second $s');
      }
      expect(e.phase, RecordPhase.recording);
      expect(e.activeMs(t0 + 160000), 101000, reason: 'back to when the stop began');
      expect(e.currentSpeed(t0 + 160000), 0);
      for (var s = 161; s <= 260; s++) {
        e.feed(s, 150 + (s - 160) * 1.5, speed: 1.5);
      }
      expect(e.autoPaused, isFalse);
      expect(e.activeMs(t0 + 260000), 201000);
      expect(e.distance, closeTo(300, 4));
      expect(e.points.map((p) => p.segment).toSet(), {0, 1});
      // The server refuses a track that lasts longer than the clock.
      var onTrack = 0;
      for (var i = 1; i < e.points.length; i++) {
        final a = e.points[i - 1], b = e.points[i];
        expect(b.timeMs, greaterThan(a.timeMs));
        if (a.segment == b.segment) onTrack += b.timeMs - a.timeMs;
      }
      expect(onTrack, lessThanOrEqualTo(e.activeMs(t0 + 260000)));
    });

    test('is not fooled by drift, lost signal or a leap', () {
      final e = walk(100);
      for (var s = 101; s <= 130; s++) {
        e.feed(s, 150, speed: 0);
      }
      expect(e.autoPaused, isTrue);
      expect(e.feed(131, 156, speed: .4), FixOutcome.stationary);
      expect(e.feed(190, 150, speed: 0), FixOutcome.stationary, reason: 'signal came back in the same place');
      expect(e.feed(191, 450, speed: 1), FixOutcome.jump);
      expect(e.autoPaused, isTrue);

      final lost = walk(100);
      expect(lost.autoPaused, isFalse);
      expect(lost.activeMs(t0 + 130000), 130000, reason: 'no signal is not standing still');
    });

    test('slow walking with a rough signal keeps the clock running', () {
      final e = TrackEngine(Sport.hike)..setAutoPause(true, t0);
      e.start(t0);
      for (var s = 0; s <= 300; s += 2) {
        e.feed(s, s * .6, acc: 20, speed: .6);
        expect(e.autoPaused, isFalse);
      }
    });

    test('pausing, finishing and switching it off all work during a stop', () {
      TrackEngine stopped() {
        final e = walk(100);
        for (var s = 101; s <= 120; s++) {
          e.feed(s, 150, speed: 0);
        }
        return e;
      }

      final paused = stopped()..pause(t0 + 125000);
      expect((paused.autoPaused, paused.activeMs(t0 + 999000)), (false, 101000));
      paused.resume(t0 + 200000);
      expect(paused.activeMs(t0 + 210000), 111000);
      expect((stopped()..finish(t0 + 130000)).activeMsStored, 101000);
      final off = stopped()..setAutoPause(false, t0 + 130000);
      expect((off.autoPaused, off.activeMs(t0 + 140000)), (false, 111000));
      off.feed(141, 150, speed: 0);
      off.feed(170, 150, speed: 0);
      expect(off.autoPaused, isFalse);
      expect(walk(100, on: false).autoPaused, isFalse);
    });
  });
}
