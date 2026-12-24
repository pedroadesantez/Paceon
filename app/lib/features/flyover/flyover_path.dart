import 'dart:math' as math;

import '../record/engine/geo.dart';

/// The way a flyover follows. Positions along it are in metres "travelled", which include the
/// straight hops across pauses and lost signal. [distance] leaves those out.
class FlyoverPath {
  FlyoverPath(Iterable<List<LatLngPoint>> lines) {
    for (final line in lines) {
      if (line.length < 2) continue;
      for (final (i, p) in line.indexed) {
        final last = _points.lastOrNull;
        final step = last == null ? 0.0 : haversine(last.lat, last.lng, p.lat, p.lng);
        _points.add(p);
        _travelled.add((_travelled.lastOrNull ?? 0) + step);
        _distance.add((_distance.lastOrNull ?? 0) + (i == 0 ? 0 : step));
        _starts.add(i == 0);
      }
    }
  }

  final List<LatLngPoint> _points = [];
  final List<double> _travelled = [], _distance = [];
  final List<bool> _starts = [];

  double get length => _travelled.lastOrNull ?? 0;
  double get total => _distance.lastOrNull ?? 0;

  /// Half the stretch used to steady the camera, so it does not copy every wobble of the GPS.
  double get _steady => (length * .02).clamp(20.0, 250.0);

  /// Long routes fly faster, not for minutes on end.
  Duration get duration => Duration(milliseconds: (12000 + total / 1000 * 4500).clamp(12000, 60000).round());

  double get zoom => switch (total) {
    < 3000 => 16,
    < 10000 => 15.3,
    < 30000 => 14.5,
    _ => 13.5,
  };

  /// The last point at or before [s].
  int _index(double s) {
    var low = 0, high = _points.length - 1;
    while (low < high) {
      final mid = (low + high + 1) >> 1;
      _travelled[mid] <= s ? low = mid : high = mid - 1;
    }
    return low;
  }

  double _part(int i, double s) {
    if (i + 1 >= _points.length) return 0;
    final step = _travelled[i + 1] - _travelled[i];
    return step <= 0 ? 0 : ((s - _travelled[i]) / step).clamp(0.0, 1.0);
  }

  LatLngPoint at(double s) {
    final i = _index(s), t = _part(i, s);
    if (t == 0) return _points[i];
    final a = _points[i], b = _points[i + 1];
    return (lat: a.lat + (b.lat - a.lat) * t, lng: a.lng + (b.lng - a.lng) * t);
  }

  double distance(double s) {
    final i = _index(s), t = _part(i, s);
    return t == 0 ? _distance[i] : _distance[i] + (_distance[i + 1] - _distance[i]) * t;
  }

  /// What the camera looks at: the middle of the stretch around [s].
  LatLngPoint target(double s) {
    var lat = 0.0, lng = 0.0;
    for (var k = -2; k <= 2; k++) {
      final p = at((s + k * _steady / 2).clamp(0, length));
      lat += p.lat / 5;
      lng += p.lng / 5;
    }
    return (lat: lat, lng: lng);
  }

  /// The direction of travel in degrees from north, looking further ahead than behind.
  double heading(double s) {
    final from = (s - _steady).clamp(0.0, math.max(0.0, length - _steady)).toDouble();
    final a = at(from), b = at((s + 2 * _steady).clamp(0, length));
    final east = (b.lng - a.lng) * math.cos(a.lat * math.pi / 180), north = b.lat - a.lat;
    return east == 0 && north == 0 ? 0 : (math.atan2(east, north) * 180 / math.pi + 360) % 360;
  }

  /// The route up to [s], still split where recording stopped.
  List<List<LatLngPoint>> done(double s) {
    final out = <List<LatLngPoint>>[], end = _index(s);
    for (var i = 0; i <= end; i++) {
      if (_starts[i]) out.add([]);
      out.last.add(_points[i]);
    }
    if (end + 1 < _points.length && !_starts[end + 1] && out.isNotEmpty) out.last.add(at(s));
    return out;
  }

  /// How far along the route [p] is.
  double nearest(LatLngPoint p) {
    var best = double.infinity, found = 0.0;
    final squash = math.cos(p.lat * math.pi / 180);
    for (var i = 0; i + 1 < _points.length; i++) {
      final a = _points[i], b = _points[i + 1];
      final dx = (b.lng - a.lng) * squash, dy = b.lat - a.lat, px = (p.lng - a.lng) * squash, py = p.lat - a.lat;
      final size = dx * dx + dy * dy, t = size == 0 ? 0.0 : ((px * dx + py * dy) / size).clamp(0.0, 1.0);
      final off = math.pow(px - dx * t, 2) + math.pow(py - dy * t, 2);
      if (off < best) {
        best = off.toDouble();
        found = _travelled[i] + (_travelled[i + 1] - _travelled[i]) * t;
      }
    }
    return found;
  }
}

/// Where to look from straight above to see all of [points] in a [width] by [height] space.
({LatLngPoint centre, double zoom}) overviewOf(Iterable<LatLngPoint> points, double width, double height) {
  // Web Mercator, with the whole world as 1 by 1. At zoom 0 the world is 512 pixels wide.
  double y(double lat) => .5 - math.log(math.tan(math.pi / 4 + lat * math.pi / 360)) / (2 * math.pi);
  final xs = points.map((p) => p.lng / 360 + .5), ys = points.map((p) => y(p.lat));
  final left = xs.reduce(math.min), right = xs.reduce(math.max);
  final top = ys.reduce(math.min), bottom = ys.reduce(math.max);
  final scale = math.min(width / math.max(right - left, 1e-9), height / math.max(bottom - top, 1e-9));
  final lat = (2 * math.atan(math.exp((.5 - (top + bottom) / 2) * 2 * math.pi)) - math.pi / 2) * 180 / math.pi;
  return (
    centre: (lat: lat, lng: ((left + right) / 2 - .5) * 360),
    zoom: (math.log(scale / 512) / math.ln2).clamp(1, 17),
  );
}

/// The altitude at [metres]: the middle value of the readings around it, since a single bad GPS
/// reading can be off by a thousand metres.
double? altitudeAt(List<({double metres, double altitude})> profile, double metres) {
  if (profile.length < 2) return null;
  final i = math.max(0, profile.lastIndexWhere((p) => p.metres <= metres));
  final near = [for (var k = math.max(0, i - 4); k <= math.min(profile.length - 1, i + 4); k++) profile[k].altitude]
    ..sort();
  return near[near.length ~/ 2];
}

/// Turns the camera from one heading towards another the short way round, gently.
double turnTowards(double from, double to, double seconds) {
  final gap = (to - from + 540) % 360 - 180, most = 50 * seconds;
  return (from + (gap * (1 - math.exp(-seconds / .8))).clamp(-most, most) + 360) % 360;
}
