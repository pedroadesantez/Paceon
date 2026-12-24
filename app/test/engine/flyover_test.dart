import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:paceon/features/flyover/flyover_path.dart';
import 'package:paceon/features/record/engine/geo.dart';

void main() {
  const m = 1 / 111195; // one metre in degrees at the equator
  List<LatLngPoint> east(double from, double to, {double lat = 0}) => [
    for (var x = from; x <= to; x += 50) (lat: lat * m, lng: x * m),
  ];

  test('follows the route and leaves pauses out of the distance', () {
    final p = FlyoverPath([east(0, 500), east(800, 1300)]);
    expect(p.length, closeTo(1300, 1));
    expect(p.total, closeTo(1000, 1));
    expect(p.at(250).lng / m, closeTo(250, .5));
    expect(p.distance(650), closeTo(500, 1), reason: 'halfway across the gap');
    expect(p.distance(p.length), closeTo(1000, 1));
    expect(p.done(275).single.last.lng / m, closeTo(275, .5));
    expect(p.done(650), hasLength(1), reason: 'the gap is not drawn');
    expect(p.done(p.length).map((l) => l.length), [11, 11]);
    expect(p.at(-5), p.at(0));
    expect(p.at(1e9).lng / m, closeTo(1300, .5));
  });

  test('looks where it is going, to the very end', () {
    final p = FlyoverPath([
      [...east(0, 1000), for (var y = 50.0; y <= 1000; y += 50) (lat: y * m, lng: 1000 * m)],
    ]);
    expect(p.heading(300), closeTo(90, .1));
    expect(p.heading(1700), closeTo(0, .1));
    expect(p.heading(p.length), closeTo(0, .1));
    expect(p.target(300).lng / m, closeTo(300, 1));
  });

  test('turns the short way and never spins', () {
    expect(turnTowards(350, 10, .1), inInclusiveRange(350, 360));
    expect(turnTowards(10, 350, .1), inInclusiveRange(0, 10));
    expect(turnTowards(0, 180, .1).abs() % 355, lessThanOrEqualTo(5.001), reason: 'at most 50 degrees a second');
    var h = 0.0;
    for (var i = 0; i < 600; i++) {
      h = turnTowards(h, 120, 1 / 60);
    }
    expect(h, closeTo(120, .1));
  });

  test('photos stop the flight where they were taken', () {
    final p = FlyoverPath([east(0, 1000)]);
    expect(p.nearest((lat: 8 * m, lng: 420 * m)), closeTo(420, .5));
    expect(p.nearest((lat: 0, lng: -90 * m)), 0);
  });

  test('one wild altitude reading is ignored', () {
    final profile = [
      for (var i = 0; i < 40; i++) (metres: i * 25.0, altitude: i == 18 ? 1020.0 : (i == 19 ? 1660.0 : 2090.0 + i)),
    ];
    for (var d = 0.0; d <= 1000; d += 10) {
      expect(altitudeAt(profile, d), inInclusiveRange(2090, 2130));
    }
    expect(altitudeAt(const [], 5), isNull);
  });

  test('the last view holds the whole route', () {
    final v = overviewOf(east(0, 1000), 300, 400);
    expect(v.centre.lng / m, closeTo(500, 1));
    expect(v.centre.lat, closeTo(0, 1e-9));
    // 1000 m over 300 pixels, where zoom 0 shows 360 degrees in 512 pixels.
    expect(512 * math.pow(2, v.zoom) * 1000 * m / 360, closeTo(300, 1));
    expect(overviewOf([(lat: 0.05, lng: 36)], 300, 400).zoom, 17);
  });

  test('flights last between 12 seconds and a minute', () {
    expect(FlyoverPath([east(0, 200)]).duration.inSeconds, 12);
    expect(FlyoverPath([east(0, 42000)]).duration.inSeconds, 60);
    expect(FlyoverPath(const []).total, 0);
  });
}
