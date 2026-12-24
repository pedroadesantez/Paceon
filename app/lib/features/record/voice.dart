import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter_tts/flutter_tts.dart';

import '../../core/format.dart';
import 'engine/route_follower.dart';
import 'engine/track_engine.dart';
import 'recorder.dart';

/// "1 hour 3 minutes 20 seconds", as a voice should read it.
String spokenDuration(num seconds) {
  final s = seconds.round();
  final parts = [(s ~/ 3600, 'hour'), (s ~/ 60 % 60, 'minute'), (s % 60, 'second')].where((p) => p.$1 > 0);
  return parts.isEmpty ? '0 seconds' : parts.map((p) => '${p.$1} ${p.$2}${p.$1 == 1 ? '' : 's'}').join(' ');
}

/// Decides what to say during one recording: every full kilometre or mile, and when the clock
/// stops or starts by itself.
class VoiceCues {
  int? _done;
  int? _lastMs; // null when the start of this kilometre was not seen
  double? _unit;
  bool _autoPaused = false;

  String? next(TrackEngine e, int now, Units units) {
    final unit = units.distanceUnit, done = e.distance ~/ unit, ms = e.activeMs(now);
    if (_done == null || unit != _unit) {
      // A new recording, one recovered halfway, or a change between kilometres and miles.
      _lastMs = e.distance == 0 ? ms : null;
      _done = done;
      _unit = unit;
      _autoPaused = e.autoPaused;
      return null;
    }
    final wasPaused = _autoPaused;
    _autoPaused = e.autoPaused;
    if (done > _done!) {
      final split = _lastMs == null || done != _done! + 1 ? null : ms - _lastMs!;
      _done = done;
      _lastMs = ms;
      return _distance(e, now, units, done, split);
    }
    if (e.phase != RecordPhase.recording || wasPaused == _autoPaused) return null;
    return _autoPaused ? 'Paused' : 'Resumed';
  }

  static String _distance(TrackEngine e, int now, Units units, int done, int? splitMs) {
    final name = units.imperial ? 'mile' : 'kilometre';
    final effort = !e.sport.usesPace
        ? ' Average speed, ${units.speed(e.averageSpeed(now))} ${name}s per hour.'
        : splitMs == null
        ? ''
        : ' Last $name, ${spokenDuration(splitMs / 1000)}.';
    return '$done $name${done == 1 ? '' : 's'}. Time, ${spokenDuration(e.activeMs(now) / 1000)}.$effort';
  }
}

/// What to say when someone reaches, leaves or completes the route they follow.
String? routeCue(RouteStatus? before, RouteStatus? now) => before == now
    ? null
    : switch (now) {
        RouteStatus.on => before == RouteStatus.off ? 'Back on route' : 'You are on the route',
        RouteStatus.off => 'Off route',
        RouteStatus.finished => 'Route finished',
        _ => null,
      };

/// Speaks during a recording, whichever screen is open and with the phone locked.
class VoiceCoach {
  VoiceCoach(this._recorder, {required this.say, required this.units}) {
    _sub = _recorder.changes.listen((_) => _onChange());
  }

  final Recorder _recorder;
  final void Function(String) say;
  final Units Function() units;
  bool enabled = true;
  late final StreamSubscription<void> _sub;
  String? _id;
  VoiceCues _cues = VoiceCues();
  RouteFollower? _route;
  RouteStatus? _status;

  void _onChange() {
    if (!_recorder.active) {
      _id = null;
      return;
    }
    if (_id != _recorder.id) {
      _id = _recorder.id;
      _cues = VoiceCues();
      _route = null;
    }
    final route = _recorder.following;
    if (!identical(route, _route)) {
      _route = route;
      _status = route?.status;
    }
    final turn = routeCue(_status, route?.status);
    _status = route?.status;
    // Also followed while silent, so switching the voice on does not announce old kilometres.
    final text = _cues.next(_recorder.engine, _recorder.now(), units());
    if (enabled && (text ?? turn) != null) say([?text, ?turn].join('. '));
  }

  Future<void> dispose() => _sub.cancel();
}

/// The phone's own voice. Music is turned down while it speaks.
class DeviceVoice {
  FlutterTts? _tts;

  Future<FlutterTts> _open() async {
    final tts = FlutterTts();
    await tts.setLanguage('en-US');
    // Waits its turn, so "Off route" does not cut a kilometre short.
    if (Platform.isAndroid) await tts.setQueueMode(1);
    if (Platform.isIOS) {
      await tts.setSharedInstance(true);
      await tts.setIosAudioCategory(IosTextToSpeechAudioCategory.playback, [
        IosTextToSpeechAudioCategoryOptions.duckOthers,
        IosTextToSpeechAudioCategoryOptions.mixWithOthers,
      ], IosTextToSpeechAudioMode.voicePrompt);
    }
    return _tts = tts;
  }

  Future<void> say(String text) async {
    try {
      await (_tts ?? await _open()).speak(text, focus: true);
    } catch (e) {
      // A phone without a voice still records.
      debugPrint('Not spoken: $e');
    }
  }
}
