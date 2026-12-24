import 'dart:math' as math;

import 'geo.dart';

/// A saved route chosen to be followed, small enough to keep with the recording.
class PlannedRoute {
  PlannedRoute({required this.id, required this.name, required this.polylines, this.distanceM})
    : lines = [
        for (final l in polylines.map(decodePolyline))
          if (l.length > 1) l,
      ];

  factory PlannedRoute.fromJson(Map<String, dynamic> j) => PlannedRoute(
    id: j['id'],
    name: j['name'],
    polylines: List<String>.from(j['polylines']),
    distanceM: (j['distance_m'] as num?)?.toDouble(),
  );

  final String id, name;
  final List<String> polylines;
  final List<List<LatLngPoint>> lines;

  /// The saved distance. The line is slightly simplified, so it measures a little less.
  final double? distanceM;

  Map<String, Object?> toJson() => {'id': id, 'name': name, 'polylines': polylines, 'distance_m': distanceM};
}

/// [joining] until the route is first reached.
enum RouteStatus { joining, on, off, finished }

/// Works out where on a route someone is, from readings alone.
///
/// Pure Dart, like the track engine. Where the route meets itself, as in a loop or an out and
/// back, the place that continues from the furthest point so far wins.
class RouteFollower {
  RouteFollower(this.route) {
    for (final l in route.lines) {
      for (var i = 0; i + 1 < l.length; i++) {
        final length = haversine(l[i].lat, l[i].lng, l[i + 1].lat, l[i + 1].lng);
        _legs.add((a: l[i], b: l[i + 1], from: total, length: length));
        total += length;
      }
    }
  }

  static const onM = 35.0, offM = 50.0, finishM = 30.0;

  final PlannedRoute route;
  final List<({LatLngPoint a, LatLngPoint b, double from, double length})> _legs = [];

  /// The length of the line in metres.
  double total = 0;

  double get _scale => total == 0 ? 1 : (route.distanceM ?? total) / total;

  /// The length to show.
  double get length => total * _scale;
  RouteStatus status = RouteStatus.joining;

  /// Metres between the last reading and the nearest part of the route.
  double? away;

  bool _reversed = false;
  double? _at;
  double _reached = 0, _joinedAt = 0, _moved = 0, _backwards = 0;
  LatLngPoint? _last;
  int? _strayMs;
  int _strays = 0;

  /// Metres to the end, in the direction of travel.
  double get left => status == RouteStatus.finished ? 0 : math.max(0, total - (_at ?? 0)) * _scale;

  LatLngPoint get start => _reversed ? _legs.last.b : _legs.first.a;
  LatLngPoint get end => _reversed ? _legs.first.a : _legs.last.b;

  void onFix(LatLngPoint p, double accuracy, int ms) {
    if (_legs.isEmpty || status == RouteStatus.finished) return;
    final last = _last;
    if (last != null) _moved += haversine(last.lat, last.lng, p.lat, p.lng);
    _last = p;

    final near = [for (final leg in _legs) _nearest(leg, p)];
    final best = near.map((n) => n.away).reduce(math.min);
    away = best;
    if (best > onM) return _stray(best, accuracy, ms);
    _strayMs = null;
    _strays = 0;

    double? at;
    for (final n in near) {
      if (n.away <= math.min(best + 15, onM) && (at == null || _cost(n.at) < _cost(at))) at = n.at;
    }
    if (status == RouteStatus.joining) {
      _joinedAt = at!;
      _moved = 0;
    }
    status = RouteStatus.on;
    _advance(at!);
    if (total - _at! <= finishM && _moved >= (total - _joinedAt) * .6) status = RouteStatus.finished;
  }

  /// Going back costs more than going on, so the turn of an out and back is taken as a turn.
  double _cost(double at) => at >= _reached ? at - _reached : (_reached - at) * 2;

  void _advance(double at) {
    final step = at - (_at ?? at);
    _at = at;
    _reached = math.max(_reached, at);
    // A larger step is a shortcut or the start of a loop, and says nothing about direction.
    if (step.abs() < 100) _backwards = math.max(0, _backwards + (step < 0 ? -step : -2 * step));
    if (_backwards < 60) return;
    _reversed = !_reversed;
    _backwards = 0;
    _at = _reached = total - at;
    _joinedAt = math.max(0, _at! - 100);
    _moved = 100;
  }

  /// One stray reading is GPS noise. Several in a row over some seconds are a wrong turn.
  void _stray(double best, double accuracy, int ms) {
    if (status != RouteStatus.on) return;
    if (best <= offM + math.min(accuracy, 20)) return;
    _strayMs ??= ms;
    if (++_strays >= 3 && ms - _strayMs! >= 6000) status = RouteStatus.off;
  }

  ({double at, double away}) _nearest(({LatLngPoint a, LatLngPoint b, double from, double length}) leg, LatLngPoint p) {
    final squash = math.cos(p.lat * math.pi / 180);
    final dx = (leg.b.lng - leg.a.lng) * squash, dy = leg.b.lat - leg.a.lat;
    final px = (p.lng - leg.a.lng) * squash, py = p.lat - leg.a.lat;
    final size = dx * dx + dy * dy, t = size == 0 ? 0.0 : ((px * dx + py * dy) / size).clamp(0.0, 1.0);
    final off = math.sqrt(math.pow(px - dx * t, 2) + math.pow(py - dy * t, 2)) * math.pi / 180 * earthRadiusM;
    final at = leg.from + leg.length * t;
    return (at: _reversed ? total - at : at, away: off);
  }
}
