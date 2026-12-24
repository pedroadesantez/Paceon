import 'dart:math' as math;

import '../../../core/sport.dart';
import 'geo.dart';
import 'track.dart';

enum RecordPhase { ready, recording, paused, finished }

enum Signal { searching, weak, fair, good }

enum FixOutcome { accepted, notRecording, weak, stale, stationary, jump }

/// Turns raw location readings into a trustworthy track.
///
/// Pure Dart: no plugins, no clock. Callers pass the time in, which makes pauses, gaps and
/// crashes testable. Nothing here invents a position: readings are kept or dropped.
class TrackEngine {
  TrackEngine(this.sport);

  /// Rebuilds the state of an interrupted recording from what was saved on disk.
  factory TrackEngine.restore({
    required Sport sport,
    required int startedMs,
    required int activeMs,
    required int segment,
    required List<TrackPoint> points,
    bool mocked = false,
  }) {
    final e = TrackEngine(sport)
      ..phase = RecordPhase.paused
      ..startedMs = startedMs
      .._activeMs = activeMs
      .._segment = segment
      ..mocked = mocked;
    for (final p in points) {
      e._append(p);
    }
    e._last = null; // the next point opens a new segment
    return e;
  }

  static const maxAccuracyM = 30.0;
  static const gapMs = 45000;
  static const signalTimeoutMs = 10000;

  /// Standing still for this long pauses the clock, when [autoPause] is on.
  static const autoPauseMs = 6000;

  final Sport sport;
  RecordPhase phase = RecordPhase.ready;
  int? startedMs, endedMs;
  bool mocked = false;
  final List<TrackPoint> points = [];
  double distance = 0;

  int _activeMs = 0;
  int? _resumedMs;
  int _segment = 0;
  TrackPoint? _last;
  int? _lastUsableMs, _lastFixMs;
  double? _lastAccuracy;
  double _speed = 0;
  double? _climb;
  int _climbAt = 0;
  bool _autoPause = false, _autoPaused = false;
  Fix? _still;
  int? _stillSinceMs;
  Fix? _jump;
  int _jumps = 0;
  int? _clockOffset;

  int get segment => _segment;
  int get activeMsStored => _activeMs;
  int? get resumedMs => _resumedMs;

  /// The clock has stopped by itself and starts again on the next movement. The phase stays
  /// [RecordPhase.recording].
  bool get autoPaused => _autoPaused;

  /// The same figure the finished activity gets. Worked out again only when there are new points,
  /// because later readings can show that earlier ones were wrong.
  double? get elevationGain {
    if (_climbAt != points.length) {
      _climbAt = points.length;
      _climb = climbOf(points, smoothAltitudes(points));
    }
    return _climb;
  }

  double? get accuracy => _lastAccuracy;

  int activeMs(int now) => _activeMs + (_resumedMs == null ? 0 : math.max(0, now - _resumedMs!));
  double averageSpeed(int now) => activeMs(now) < 1000 ? 0 : distance / (activeMs(now) / 1000);

  /// Zero once readings stop arriving, rather than freezing on the last value.
  double currentSpeed(int now) =>
      phase == RecordPhase.recording && _lastUsableMs != null && now - _lastUsableMs! < 8000 ? _speed : 0;

  Signal signal(int now) {
    if (_lastFixMs == null || now - _lastFixMs! > signalTimeoutMs) return Signal.searching;
    final a = _lastAccuracy!;
    return a <= 12 ? Signal.good : (a <= maxAccuracyM ? Signal.fair : Signal.weak);
  }

  void setAutoPause(bool on, int now) {
    _autoPause = on;
    if (!on && _autoPaused) _break(now);
    _still = null;
    _stillSinceMs = null;
  }

  /// Opens a new segment, and starts the clock again if it had stopped by itself.
  void _break(int ms) {
    _segment++;
    if (_autoPaused) {
      _autoPaused = false;
      _resumedMs = ms;
      _last = null;
    }
  }

  void start(int now) {
    assert(phase == RecordPhase.ready);
    startedMs = now;
    _resumedMs = now;
    phase = RecordPhase.recording;
  }

  void pause(int now) {
    if (phase != RecordPhase.recording) return;
    _activeMs = activeMs(now);
    _resumedMs = null;
    _autoPaused = false;
    _still = null;
    _stillSinceMs = null;
    _speed = 0;
    phase = RecordPhase.paused;
  }

  void resume(int now) {
    if (phase != RecordPhase.paused) return;
    _resumedMs = now;
    if (points.isNotEmpty) _segment = points.last.segment + 1;
    _last = null;
    _jump = null;
    _jumps = 0;
    _lastUsableMs = null;
    phase = RecordPhase.recording;
  }

  void finish(int now) {
    pause(now);
    endedMs = now;
    phase = RecordPhase.finished;
  }

  /// [now] is the phone's clock when the reading arrived.
  FixOutcome onFix(Fix raw, int now) {
    // GPS time and phone time can disagree. The smallest delay seen is the real offset;
    // anything larger is delivery latency (Android batches readings in the background).
    final delta = now - raw.timeMs;
    _clockOffset = _clockOffset == null ? delta : math.min(_clockOffset!, delta);
    final fix = raw.at(raw.timeMs + (_clockOffset!.abs() < 2000 ? 0 : _clockOffset!));

    _lastFixMs = now;
    _lastAccuracy = fix.accuracy;
    if (phase != RecordPhase.recording) return FixOutcome.notRecording;
    if (fix.accuracy > maxAccuracyM || !fix.lat.isFinite || !fix.lng.isFinite) return FixOutcome.weak;
    if ((_resumedMs != null && fix.timeMs < _resumedMs!) ||
        (_last != null && fix.timeMs <= _last!.timeMs) ||
        (_still != null && fix.timeMs <= _still!.timeMs)) {
      return FixOutcome.stale;
    }
    if (fix.mocked) mocked = true;

    final previousUsable = _lastUsableMs;
    final last = _last;
    if (!_autoPaused && last != null && previousUsable != null && fix.timeMs - previousUsable > gapMs) {
      // Signal was lost. We do not know the path taken, so we do not count it.
      _break(fix.timeMs);
      return _accept(fix, null);
    }
    if (last == null) return _accept(fix, null);

    final moved = haversine(last.lat, last.lng, fix.lat, fix.lng);
    final seconds = (fix.timeMs - last.timeMs) / 1000;
    // After a long stop, a leap looks slow when measured from when the stop began.
    final still = _autoPaused ? _still : null;
    final leap = still == null ? moved : haversine(still.lat, still.lng, fix.lat, fix.lng);
    final leapSeconds = still == null ? seconds : (fix.timeMs - still.timeMs) / 1000;
    if (math.max(0, leap - fix.accuracy) / leapSeconds > sport.maxSpeed) return _onJump(fix);
    _jumps = 0;
    _jump = null;
    _lastUsableMs = fix.timeMs;

    final standing = fix.speed != null && fix.speed! < 0.3 && moved < fix.accuracy * 2;
    // GPS drifts while standing, so waking up takes real speed or a clear distance.
    final drifting = _autoPaused && (fix.speed ?? 1) < 0.5 && moved < fix.accuracy * 2;
    if (standing || drifting || moved < (fix.accuracy * 0.5).clamp(3.0, 10.0)) {
      if (standing || seconds > 5) _speed = 0;
      _onStationary(fix, standing);
      return FixOutcome.stationary;
    }
    if (_autoPaused) {
      // Start from the last reading of the stop, so the first steps count.
      final from = still != null && fix.timeMs - still.timeMs <= 10000 ? still : null;
      _break(from?.timeMs ?? fix.timeMs);
      if (from != null) _append(_point(from));
    }
    _still = null;
    _stillSinceMs = null;
    return _accept(fix, moved / seconds);
  }

  /// Only a phone that reports no speed counts as standing. Lost signal never pauses the clock.
  void _onStationary(Fix fix, bool standing) {
    if (standing) {
      _still = fix;
      final since = _stillSinceMs ??= fix.timeMs;
      if (_autoPause && !_autoPaused && fix.timeMs - since >= autoPauseMs) {
        // The clock goes back to when the stop began.
        _activeMs = activeMs(since);
        _resumedMs = null;
        _autoPaused = true;
      }
    } else if (!_autoPaused) {
      _still = null;
      _stillSinceMs = null;
    }
  }

  /// One bad reading is dropped. Five in a row that agree with each other mean the earlier
  /// position was the wrong one, so start again from here without counting the jump.
  FixOutcome _onJump(Fix fix) {
    final j = _jump;
    final agrees =
        j != null &&
        fix.timeMs > j.timeMs &&
        haversine(j.lat, j.lng, fix.lat, fix.lng) / ((fix.timeMs - j.timeMs) / 1000) <= sport.maxSpeed;
    _jumps = agrees ? _jumps + 1 : 1;
    _jump = fix;
    if (_jumps < 5) return FixOutcome.jump;
    _break(fix.timeMs);
    _still = null;
    _stillSinceMs = null;
    _jumps = 0;
    _jump = null;
    return _accept(fix, null);
  }

  FixOutcome _accept(Fix f, double? measured) {
    _lastUsableMs = f.timeMs;
    final speed = f.speed ?? measured;
    if (speed != null) _speed = _speed == 0 ? speed : _speed * 0.6 + speed * 0.4;
    _append(_point(f));
    return FixOutcome.accepted;
  }

  TrackPoint _point(Fix f) => TrackPoint(
    segment: _segment,
    timeMs: f.timeMs,
    lat: f.lat,
    lng: f.lng,
    accuracy: f.accuracy,
    altitude: f.altitude,
    speed: f.speed,
  );

  void _append(TrackPoint p) {
    final last = points.lastOrNull;
    if (last != null && last.segment == p.segment) distance += haversine(last.lat, last.lng, p.lat, p.lng);
    points.add(p);
    _last = p;
  }
}
