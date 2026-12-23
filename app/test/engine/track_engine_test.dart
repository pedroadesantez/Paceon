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
}
