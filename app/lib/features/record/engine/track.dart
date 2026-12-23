import 'dart:math' as math;

import 'geo.dart';

/// A raw reading from the location provider.
class Fix {
  const Fix({
    required this.timeMs,
    required this.lat,
    required this.lng,
    required this.accuracy,
    this.altitude,
    this.speed,
    this.mocked = false,
  });

  final int timeMs;
  final double lat, lng, accuracy;
  final double? altitude, speed;
  final bool mocked;

  Fix at(int ms) =>
      Fix(timeMs: ms, lat: lat, lng: lng, accuracy: accuracy, altitude: altitude, speed: speed, mocked: mocked);
}

/// A reading that passed filtering. Only these are stored, counted and uploaded.
class TrackPoint {
  const TrackPoint({
    required this.segment,
    required this.timeMs,
    required this.lat,
    required this.lng,
    required this.accuracy,
    this.altitude,
    this.speed,
  });

  final int segment, timeMs;
  final double lat, lng, accuracy;
  final double? altitude, speed;

  /// Wire format of `sync_activity`.
  List<Object?> toWire() => [segment, timeMs, lat, lng, altitude, accuracy, speed];

  factory TrackPoint.fromWire(List<dynamic> w) => TrackPoint(
    segment: (w[0] as num).toInt(),
    timeMs: (w[1] as num).toInt(),
    lat: (w[2] as num).toDouble(),
    lng: (w[3] as num).toDouble(),
    altitude: (w[4] as num?)?.toDouble(),
    accuracy: (w[5] as num).toDouble(),
    speed: (w[6] as num?)?.toDouble(),
  );
}

typedef Split = ({double metres, double seconds});

/// Statistics for a finished track. Mirrors `sync_activity` in PostgreSQL so an activity
/// reads the same before and after it is uploaded.
class TrackSummary {
  TrackSummary._(this.distance, this.maxSpeed, this.elevationGain, this.splitsKm, this.splitsMi, this.profile);

  final double distance, maxSpeed;
  final double? elevationGain;
  final List<Split> splitsKm, splitsMi;

  /// Pairs of (metres from start, altitude).
  final List<({double metres, double altitude})> profile;

  factory TrackSummary.of(List<TrackPoint> p) {
    final n = p.length;
    final d = List.filled(n, 0.0), t = List.filled(n, 0.0);
    final alt = List<double?>.filled(n, null);
    var maxSpeed = 0.0;
    for (var i = 0; i < n; i++) {
      if (i > 0) {
        final same = p[i].segment == p[i - 1].segment;
        d[i] = d[i - 1] + (same ? haversine(p[i - 1].lat, p[i - 1].lng, p[i].lat, p[i].lng) : 0);
        t[i] = t[i - 1] + (same ? (p[i].timeMs - p[i - 1].timeMs) / 1000 : 0);
      }
      // Speed over four intervals, so one noisy point cannot set a maximum.
      if (i >= 4 && p[i - 4].segment == p[i].segment && p[i].timeMs > p[i - 4].timeMs) {
        maxSpeed = math.max(maxSpeed, (d[i] - d[i - 4]) / ((p[i].timeMs - p[i - 4].timeMs) / 1000));
      }
      var sum = 0.0, count = 0;
      for (var k = math.max(0, i - 2); k <= math.min(n - 1, i + 2); k++) {
        if (p[k].segment == p[i].segment && p[k].altitude != null) {
          sum += p[k].altitude!;
          count++;
        }
      }
      if (count > 0) alt[i] = sum / count;
    }
    final every = math.max(1, n ~/ 120);
    return TrackSummary._(n == 0 ? 0 : d.last, maxSpeed, _gain(alt, p), _splits(d, t, 1000), _splits(d, t, 1609.344), [
      for (var i = 0; i < n; i += every)
        if (alt[i] != null) (metres: d[i], altitude: alt[i]!),
    ]);
  }

  static double? _gain(List<double?> alt, List<TrackPoint> p) {
    final climb = ClimbMeter();
    for (var i = 0; i < alt.length; i++) {
      if (alt[i] != null) climb.add(alt[i]!, p[i].segment);
    }
    return climb.gain;
  }

  static List<Split> _splits(List<double> d, List<double> t, double unit) {
    final out = <Split>[];
    var mark = unit, prev = 0.0;
    for (var i = 1; i < d.length; i++) {
      while (d[i] >= mark && d[i] > d[i - 1]) {
        final x = t[i - 1] + (t[i] - t[i - 1]) * (mark - d[i - 1]) / (d[i] - d[i - 1]);
        out.add((metres: unit, seconds: x - prev));
        prev = x;
        mark += unit;
      }
    }
    if (d.isNotEmpty && d.last - (mark - unit) >= 50) {
      out.add((metres: d.last - (mark - unit), seconds: t.last - prev));
    }
    return out;
  }
}

/// Climb with 4 m of hysteresis: smaller changes are GPS noise.
class ClimbMeter {
  static const threshold = 4.0;
  double _gain = 0;
  double? _ref;
  int? _segment;

  double? get gain => _ref == null ? null : _gain;

  void add(double altitude, int segment) {
    final ref = _ref;
    if (ref == null || segment != _segment) {
      _ref = altitude;
      _segment = segment;
    } else if (altitude - ref >= threshold) {
      _gain += altitude - ref;
      _ref = altitude;
    } else if (ref - altitude >= threshold) {
      _ref = altitude;
    }
  }
}
