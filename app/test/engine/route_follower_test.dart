import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:paceon/core/format.dart';
import 'package:paceon/features/record/engine/geo.dart';
import 'package:paceon/features/record/engine/route_follower.dart';
import 'package:paceon/features/record/route_note.dart';
import 'package:paceon/features/record/voice.dart';

const m = 1 / 111195; // one metre in degrees at the equator
typedef P = (double, double);

PlannedRoute route(List<P> metres) => PlannedRoute(
  id: 'r',
  name: 'River',
  polylines: [
    encodePolyline([for (final (x, y) in metres) (lat: y * m, lng: x * m)]),
  ],
);

/// Walks through [corners] at 3 m a second with some GPS wobble, and returns every status seen.
List<RouteStatus> walk(RouteFollower f, List<P> corners, {double wobble = 6, void Function()? each}) {
  final r = math.Random(3), seen = <RouteStatus>[];
  for (var i = 0; i + 1 < corners.length; i++) {
    final ((ax, ay), (bx, by)) = (corners[i], corners[i + 1]);
    final steps = math.max(1, (math.sqrt(math.pow(bx - ax, 2) + math.pow(by - ay, 2)) / 3).round());
    for (var s = 0; s <= steps; s++) {
      final x = ax + (bx - ax) * s / steps + (r.nextDouble() - .5) * wobble;
      final y = ay + (by - ay) * s / steps + (r.nextDouble() - .5) * wobble;
      f.onFix((lat: y * m, lng: x * m), 8, clock += 1000);
      if (seen.lastOrNull != f.status) seen.add(f.status);
      each?.call();
    }
  }
  return seen;
}

var clock = 0;

void main() {
  const loop = [(0.0, 0.0), (500.0, 0.0), (500.0, 500.0), (0.0, 500.0), (0.0, 0.0)];
  const on = RouteStatus.on, off = RouteStatus.off, finished = RouteStatus.finished;

  test('counts down along a loop and finishes only at its end', () {
    final f = RouteFollower(route(loop));
    expect(f.total, closeTo(2000, 3));
    expect(walk(f, [loop[0], loop[1]]), [on], reason: 'the start is also the end');
    expect(f.left, closeTo(1500, 12));
    expect(walk(f, loop.sublist(1)), [on, finished]);
    expect(f.left, 0);
  });

  test('a loop can be walked the other way round', () {
    final f = RouteFollower(route(loop));
    expect(walk(f, [loop[4], loop[3]]), [on]);
    expect(f.left, closeTo(1500, 12));
    expect(walk(f, [loop[3], loop[2], loop[1], loop[0]]), [on, finished]);
  });

  test('an out and back takes the turn as a turn', () {
    final f = RouteFollower(route([(0, 0), (800, 0), (0, 0)]));
    walk(f, [(0, 0), (800, 0)]);
    expect(f.left, closeTo(800, 15));
    expect(walk(f, [(800, 0), (400, 0)]), [on]);
    expect(f.left, closeTo(400, 25));
    expect(walk(f, [(400, 0), (0, 0)]), [on, finished]);
  });

  test('turning round on a one-way route counts down to its start', () {
    final f = RouteFollower(route([(0, 0), (3000, 0)]));
    walk(f, [(0, 0), (1000, 0), (700, 0)]);
    expect(f.left, closeTo(700, 15));
    expect(f.end.lng, 0);
  });

  test('a wrong turn is noticed, GPS wobble is not', () {
    final f = RouteFollower(route(loop));
    expect(walk(f, [(0, 0), (300, 0)], wobble: 40), [on]);
    var first = 0.0;
    expect(walk(f, [(300, 0), (300, -200)], each: () => first = f.status == off && first == 0 ? f.away! : first), [
      on,
      off,
    ]);
    expect(first, inInclusiveRange(55, 95), reason: 'told soon after leaving');
    expect(walk(f, [(300, -200), (300, 0), (500, 0)]), [off, on]);
    expect(f.left, closeTo(1500, 12));

    f.onFix((lat: 200 * m, lng: 200 * m), 8, clock += 1000);
    expect(f.status, on, reason: 'one stray reading');
  });

  test('joining: no warning before the route is reached, also halfway', () {
    final f = RouteFollower(route([(0, 0), (2000, 0)]));
    expect(walk(f, [(1000, 400), (1000, 40)]), [RouteStatus.joining]);
    expect(walk(f, [(1000, 40), (1000, 0), (2000, 0)]), [RouteStatus.joining, on, finished]);
  });

  test('a crossing does not skip ahead', () {
    final f = RouteFollower(route([(0, 0), (1000, 0), (1000, 500), (500, 500), (500, -500)]));
    walk(f, [(0, 0), (520, 0), (700, 0)]);
    expect(f.left, closeTo(f.total - 700, 15));
  });

  test('shows the saved distance, not that of the simplified line', () {
    final r = route(loop),
        f = RouteFollower(
          PlannedRoute.fromJson(PlannedRoute(id: r.id, name: r.name, polylines: r.polylines, distanceM: 2100).toJson()),
        );
    expect(f.length, closeTo(2100, .1));
    walk(f, [loop[0], loop[1]], wobble: 0);
    expect(f.left, closeTo(1575, 4));
  });

  test('survives storage, and a route without a line', () {
    final r = PlannedRoute.fromJson(route(loop).toJson());
    expect((r.name, RouteFollower(r).total.round()), ('River', RouteFollower(route(loop)).total.round()));
    expect(PlannedRoute(id: 'x', name: 'x', polylines: const ['']).lines, isEmpty);
  });

  test('what is shown and said', () {
    const u = Units();
    final f = RouteFollower(route(loop));
    expect(routeText(f, u, recording: false), 'River, 2.0 km.');
    expect(routeText(f, u, recording: false, here: (lat: 0, lng: 5 * m)), endsWith('You are at the start.'));
    expect(routeText(f, u, recording: false, here: (lat: 0, lng: -230 * m)), endsWith('The start is 230 m away.'));
    expect(routeText(f, u, recording: true), 'River. Waiting for GPS.');
    walk(f, [(0, 0), (500, 0)], wobble: 0);
    expect(routeText(f, u, recording: true), 'River. 1.5 km left.');
    expect(const Units(imperial: true).nearby(100), '328 ft');
    expect(const Units(imperial: true).nearby(3218.7), '2.0 mi');
    expect(routeCue(on, off), 'Off route');
    expect(routeCue(off, on), 'Back on route');
    expect(routeCue(on, on), isNull);
    expect(routeCue(on, null), isNull, reason: 'stopped following');
  });
}
