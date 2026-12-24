import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/scheduler.dart';
import 'package:flutter/services.dart';
import 'package:maplibre_gl/maplibre_gl.dart';
import 'package:material_ui/material_ui.dart';
import 'package:wakelock_plus/wakelock_plus.dart';

import '../../core/format.dart';
import '../../core/map_type.dart';
import '../../core/theme.dart';
import '../../core/widgets/route_view.dart';
import '../record/engine/geo.dart';
import 'flyover_path.dart';

typedef FlyoverPhoto = ({LatLngPoint place, String url});

enum _Stage { loading, arriving, flying, finished }

/// A drone's view of the route: a tilted camera flies along it over satellite photographs and
/// stops at each photo taken on the way.
class FlyoverScreen extends StatefulWidget {
  const FlyoverScreen({
    super.key,
    required this.lines,
    required this.title,
    required this.units,
    this.photos = const [],
    this.profile = const [],
    this.distanceM,
  });
  final List<List<LatLngPoint>> lines;
  final String title;
  final Units units;
  final List<FlyoverPhoto> photos;
  final List<({double metres, double altitude})> profile;

  /// The saved distance, which the count ends on. Null for a route with a hidden start, whose
  /// distances would not be the real ones.
  final double? distanceM;

  @override
  State<FlyoverScreen> createState() => _FlyoverState();
}

class _FlyoverState extends State<FlyoverScreen> with SingleTickerProviderStateMixin {
  static const _tilt = 60.0, _photoSeconds = 2.8;

  late final _path = FlyoverPath(widget.lines);
  late final _stops = [for (final p in widget.photos) (at: _path.nearest(p.place), photo: p)]
    ..sort((a, b) => a.at.compareTo(b.at));
  late final Ticker _ticker = createTicker(_tick);
  MapLibreMapController? _map;
  _Stage _stage = _Stage.loading;
  bool _playing = true, _sending = false, _drawing = false, _failed = false;
  double _s = 0, _heading = 0, _hold = 0, _sinceDraw = 0;
  int _speed = 1, _nextStop = 0;
  FlyoverPhoto? _photo;
  Duration _last = Duration.zero;
  Completer<void>? _idle;
  Timer? _slow;

  @override
  void initState() {
    super.initState();
    unawaited(WakelockPlus.enable().catchError((Object _) {}));
    _slow = Timer(const Duration(seconds: 20), () {
      if (_stage == _Stage.loading) setState(() => _failed = true);
    });
  }

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    for (final p in widget.photos) {
      unawaited(precacheImage(NetworkImage(p.url), context, onError: (_, _) {}));
    }
  }

  @override
  void dispose() {
    unawaited(WakelockPlus.disable().catchError((Object _) {}));
    _slow?.cancel();
    _ticker.dispose();
    super.dispose();
  }

  Future<void> _styleLoaded() async {
    final map = _map!, c = Palette.dark, ratio = MediaQuery.devicePixelRatioOf(context);
    try {
      await map.addGeoJsonSource('all', linesGeoJson(widget.lines));
      await map.addGeoJsonSource('done', linesGeoJson(const []));
      await map.addGeoJsonSource('head', pointsGeoJson([(_path.at(0), 'me')]));
      await map.addGeoJsonSource('photos', photosGeoJson([for (final p in widget.photos) p.place]));
      await map.addImage('photo-pin', await photoPin(c.ink, c.ground, ratio), false, ratio);
      Future<void> line(String source, String id, LineLayerProperties p) => map.addLineLayer(source, id, p);
      await line('all', 'all-line', _line(hexColor(Palette.volt), 5, .5));
      await line('done', 'done-casing', _line(hexColor(c.ground), 10, .8));
      await line('done', 'done-line', _line(hexColor(Palette.volt), 6, 1));
      await map.addSymbolLayer(
        'photos',
        'photo-pins',
        const SymbolLayerProperties(iconImage: 'photo-pin', iconAnchor: 'bottom', iconAllowOverlap: true),
      );
      await map.addCircleLayer(
        'head',
        'head-dot',
        CircleLayerProperties(
          circleRadius: 9,
          circleColor: hexColor(Palette.volt),
          circleStrokeColor: '#ffffff',
          circleStrokeWidth: 3,
        ),
      );
      if (mounted) await _fly();
    } catch (e) {
      debugPrint('Flyover not started: $e');
      if (mounted) setState(() => _failed = true);
    }
  }

  static LineLayerProperties _line(String color, double width, double opacity) => LineLayerProperties(
    lineColor: color,
    lineWidth: width,
    lineOpacity: opacity,
    lineCap: 'round',
    lineJoin: 'round',
  );

  /// From the whole route down to its start, then along it.
  Future<void> _fly() async {
    _ticker.stop();
    _s = 0;
    _nextStop = 0;
    _hold = 0;
    _photo = null;
    _playing = true;
    _heading = _path.heading(0);
    setState(() => _stage = _Stage.arriving);
    await _draw();
    await _map!.easeCamera(CameraUpdate.newCameraPosition(_camera()), duration: const Duration(milliseconds: 2800));
    // Give the photographs of the start a moment to arrive.
    final idle = _idle = Completer();
    await idle.future.timeout(const Duration(milliseconds: 2500), onTimeout: () {});
    if (!mounted || _stage != _Stage.arriving) return;
    setState(() => _stage = _Stage.flying);
    _last = Duration.zero;
    unawaited(_ticker.start().orCancel.catchError((Object _) {}));
  }

  CameraPosition _camera() {
    final t = _path.target(_s);
    return CameraPosition(target: LatLng(t.lat, t.lng), zoom: _path.zoom, tilt: _tilt, bearing: _heading);
  }

  void _tick(Duration now) {
    // A slow frame or a visit to another app must not make the flight jump.
    final dt = math.min((now - _last).inMicroseconds / 1e6, .05);
    _last = now;
    if (!_playing || _stage != _Stage.flying) return;
    if (_hold > 0) {
      _hold -= dt;
      if (_hold <= 0) setState(() => _photo = null);
      return;
    }
    final next = _s + _path.length / (_path.duration.inMilliseconds / 1000) * dt * _speed;
    if (_nextStop < _stops.length && next >= _stops[_nextStop].at) {
      _s = _stops[_nextStop].at;
      _photo = _stops[_nextStop++].photo;
      _hold = _photoSeconds;
      unawaited(HapticFeedback.selectionClick());
    } else {
      _s = math.min(next, _path.length);
    }
    _heading = turnTowards(_heading, _path.heading(_s), dt * _speed);
    unawaited(_send());
    _sinceDraw += dt;
    if (_sinceDraw > .05) {
      _sinceDraw = 0;
      unawaited(_draw());
    }
    setState(() {});
    if (_s >= _path.length) unawaited(_finish());
  }

  /// Skips a frame rather than queueing when the map is still busy with the last one.
  Future<void> _send() async {
    if (_sending) return;
    _sending = true;
    try {
      await _map?.moveCamera(CameraUpdate.newCameraPosition(_camera()));
    } catch (e) {
      debugPrint('Flyover frame skipped: $e');
    }
    _sending = false;
  }

  Future<void> _draw() async {
    if (_drawing) return;
    _drawing = true;
    try {
      await _map?.setGeoJsonSource('done', linesGeoJson(_path.done(_s)));
      await _map?.setGeoJsonSource('head', pointsGeoJson([(_path.at(_s), 'me')]));
    } catch (e) {
      debugPrint('Flyover line skipped: $e');
    }
    _drawing = false;
  }

  Future<void> _finish() async {
    if (_stage != _Stage.flying) return;
    _ticker.stop();
    setState(() => _stage = _Stage.finished);
    while (_drawing) {
      await Future<void>.delayed(const Duration(milliseconds: 16));
    }
    if (!mounted) return;
    await _draw();
    await _map?.animateCamera(_overview(), duration: const Duration(milliseconds: 2500));
  }

  /// The whole route from above, clear of the title and the controls.
  CameraUpdate _overview() {
    final size = MediaQuery.sizeOf(context);
    final view = overviewOf(
      widget.lines.expand((l) => l),
      math.max(size.width - 96, 100),
      math.max(size.height - 400, 100),
    );
    return CameraUpdate.newCameraPosition(
      CameraPosition(target: LatLng(view.centre.lat, view.centre.lng), zoom: view.zoom),
    );
  }

  void _seek(double value) {
    setState(() {
      _s = value * _path.length;
      _heading = _path.heading(_s);
      _hold = 0;
      _photo = null;
      _nextStop = _stops.where((p) => p.at <= _s).length;
    });
    unawaited(_send());
    unawaited(_draw());
  }

  /// The drawn line is slightly simplified, so it is a little shorter than the saved distance.
  double? get _distance {
    final saved = widget.distanceM;
    return saved == null || _path.total == 0 ? null : _path.distance(_s) / _path.total * saved;
  }

  double? get _altitude {
    final d = _distance;
    return d == null ? null : altitudeAt(widget.profile, d);
  }

  @override
  Widget build(BuildContext context) {
    final distance = _distance, altitude = _altitude;
    final start = _path.at(0), photo = _photo, flying = _stage == _Stage.flying;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            MapLibreMap(
              styleString: MapType.satellite.style(dark: true),
              initialCameraPosition: CameraPosition(target: LatLng(start.lat, start.lng), zoom: _path.zoom - 3),
              onMapCreated: (c) => _map = c,
              onStyleLoadedCallback: () => unawaited(_styleLoaded()),
              onMapIdle: () => _idle?.isCompleted == false ? _idle!.complete() : null,
              compassEnabled: false,
              rotateGesturesEnabled: false,
              scrollGesturesEnabled: false,
              tiltGesturesEnabled: false,
              zoomGesturesEnabled: false,
            ),
            if (_stage == _Stage.loading)
              ColoredBox(
                color: Colors.black,
                child: Center(
                  child: _failed
                      ? const Text(
                          'The flyover could not load. Check your connection and try again.',
                          textAlign: TextAlign.center,
                          style: TextStyle(color: Colors.white),
                        )
                      : const CircularProgressIndicator(color: Palette.volt),
                ),
              ),
            Center(
              child: IgnorePointer(
                child: AnimatedSwitcher(
                  duration: const Duration(milliseconds: 300),
                  transitionBuilder: (child, a) => FadeTransition(
                    opacity: a,
                    child: ScaleTransition(scale: Tween(begin: .85, end: 1.0).animate(a), child: child),
                  ),
                  child: photo == null
                      ? const SizedBox.shrink()
                      : Container(
                          key: ValueKey(photo.url),
                          constraints: BoxConstraints(
                            maxWidth: MediaQuery.sizeOf(context).width * .72,
                            maxHeight: MediaQuery.sizeOf(context).height * .5,
                          ),
                          padding: const EdgeInsets.all(5),
                          decoration: BoxDecoration(color: Colors.white, borderRadius: BorderRadius.circular(14)),
                          child: ClipRRect(
                            borderRadius: BorderRadius.circular(10),
                            child: Image.network(
                              photo.url,
                              semanticLabel: 'Photo taken here',
                              errorBuilder: (_, _, _) => const Padding(
                                padding: EdgeInsets.all(32),
                                child: Icon(Icons.broken_image_outlined, color: Colors.black54),
                              ),
                            ),
                          ),
                        ),
                ),
              ),
            ),
            FlyoverControls(
              title: widget.title,
              distance: distance == null ? null : widget.units.distance(distance),
              distanceUnit: widget.units.distanceLabel,
              altitude: altitude == null ? null : '${widget.units.climb(altitude)} ${widget.units.climbLabel}',
              progress: _path.length == 0 ? 0 : (_s / _path.length).clamp(0.0, 1.0),
              playing: _playing && _stage != _Stage.finished,
              finished: _stage == _Stage.finished,
              speed: _speed,
              credit: MapType.satellite.credit,
              onClose: () => Navigator.pop(context),
              onPlay: switch (_stage) {
                _Stage.flying => () => setState(() => _playing = !_playing),
                _Stage.finished => () => unawaited(_fly()),
                _ => null,
              },
              onSpeed: () => setState(() => _speed = _speed == 1 ? 2 : 1),
              onSeek: flying ? _seek : null,
            ),
          ],
        ),
      ),
    );
  }
}

class FlyoverControls extends StatelessWidget {
  const FlyoverControls({
    super.key,
    required this.title,
    required this.distance,
    required this.distanceUnit,
    required this.altitude,
    required this.progress,
    required this.playing,
    required this.finished,
    required this.speed,
    required this.credit,
    required this.onClose,
    required this.onPlay,
    required this.onSpeed,
    required this.onSeek,
  });
  final String title, distanceUnit, credit;
  final String? distance, altitude;
  final double progress;
  final bool playing, finished;
  final int speed;
  final VoidCallback onClose, onSpeed;
  final VoidCallback? onPlay;
  final ValueChanged<double>? onSeek;

  @override
  Widget build(BuildContext context) {
    final round = IconButton.styleFrom(
      backgroundColor: Colors.black54,
      foregroundColor: Colors.white,
      disabledForegroundColor: Colors.white38,
      disabledBackgroundColor: Colors.black38,
      minimumSize: const Size.square(48),
    );
    return Column(
      children: [
        Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.black87, Colors.transparent],
            ),
          ),
          child: SafeArea(
            bottom: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(12, 8, 12, 24),
              child: Row(
                children: [
                  IconButton(tooltip: 'Close', style: round, onPressed: onClose, icon: const Icon(Icons.close_rounded)),
                  const SizedBox(width: 12),
                  Expanded(
                    child: Text(
                      title,
                      maxLines: 1,
                      overflow: TextOverflow.ellipsis,
                      style: display(24, color: Colors.white),
                    ),
                  ),
                ],
              ),
            ),
          ),
        ),
        const Spacer(),
        Container(
          decoration: const BoxDecoration(
            gradient: LinearGradient(
              begin: Alignment.topCenter,
              end: Alignment.bottomCenter,
              colors: [Colors.transparent, Colors.black87],
            ),
          ),
          child: SafeArea(
            top: false,
            child: Padding(
              padding: const EdgeInsets.fromLTRB(16, 40, 16, 8),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Row(
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      if (distance != null) ...[
                        Text(distance!, style: display(48, color: Colors.white)),
                        Padding(
                          padding: const EdgeInsets.only(left: 6, bottom: 6),
                          child: Text(distanceUnit, style: display(20, color: Colors.white70)),
                        ),
                      ],
                      const Spacer(),
                      if (altitude != null)
                        Padding(
                          padding: const EdgeInsets.only(bottom: 6),
                          child: Row(
                            children: [
                              const Icon(
                                Icons.terrain_rounded,
                                color: Colors.white70,
                                size: 20,
                                semanticLabel: 'Altitude',
                              ),
                              const SizedBox(width: 4),
                              Text(altitude!, style: display(20, color: Colors.white)),
                            ],
                          ),
                        ),
                    ],
                  ),
                  Row(
                    children: [
                      IconButton(
                        tooltip: finished ? 'Play again' : (playing ? 'Pause' : 'Play'),
                        style: round,
                        onPressed: onPlay,
                        icon: Icon(
                          finished ? Icons.replay_rounded : (playing ? Icons.pause_rounded : Icons.play_arrow_rounded),
                        ),
                      ),
                      Expanded(
                        child: Slider(
                          value: progress,
                          activeColor: Palette.volt,
                          inactiveColor: Colors.white30,
                          semanticFormatterCallback: (v) => '${(v * 100).round()} percent of the route',
                          onChanged: onSeek,
                        ),
                      ),
                      TextButton(
                        style: TextButton.styleFrom(
                          backgroundColor: Colors.black54,
                          foregroundColor: Colors.white,
                          minimumSize: const Size(56, 48),
                        ),
                        onPressed: onSpeed,
                        child: Text('$speed×', semanticsLabel: 'Speed $speed times'),
                      ),
                    ],
                  ),
                  Text(credit, style: const TextStyle(color: Colors.white70, fontSize: 10)),
                ],
              ),
            ),
          ),
        ),
      ],
    );
  }
}
