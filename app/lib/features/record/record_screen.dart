import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';

import '../../core/format.dart';
import '../../core/providers.dart';
import '../../core/sport.dart';
import '../../core/theme.dart';
import '../../core/widgets/route_view.dart';
import '../../core/widgets/ui.dart';
import '../sync/local_store.dart';
import 'camera_screen.dart';
import 'engine/geo.dart';
import 'engine/track_engine.dart';
import 'location_source.dart';
import 'record_options.dart';
import 'recorder.dart';
import 'route_note.dart';

/// What to tell someone whose route is not being recorded right now. Null when all is well.
String? gpsWarning(Signal signal, {required bool hasRoute}) => switch (signal) {
  Signal.good || Signal.fair => null,
  _ when hasRoute => 'The GPS signal is lost. This part of your route is not being recorded.',
  _ => 'Your route is not being recorded yet: GPS is still searching. Stay outdoors with a clear view of the sky.',
};

class RecordScreen extends ConsumerStatefulWidget {
  const RecordScreen({super.key});
  @override
  ConsumerState<RecordScreen> createState() => _RecordState();
}

class _RecordState extends ConsumerState<RecordScreen> with WidgetsBindingObserver {
  late final Recorder _r = ref.read(recorderProvider);
  late Sport _sport = _r.engine.sport;
  LocationAccess? _access;
  LatLngPoint? _lastSeen;
  StreamSubscription<void>? _changes;
  Timer? _clock;
  bool _busy = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    _changes = _r.changes.listen((_) => mounted ? setState(() {}) : null);
    _clock = Timer.periodic(const Duration(seconds: 1), (_) => setState(() {}));
    unawaited(_check(request: true));
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(_changes?.cancel());
    _clock?.cancel();
    unawaited(_r.release());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    // The athlete may be returning from system settings.
    if (state == AppLifecycleState.resumed && _access != LocationAccess.granted) unawaited(_check());
  }

  Future<void> _check({bool request = false}) async {
    final a = await DeviceLocation.access(request: request);
    if (!mounted) return;
    setState(() => _access = a);
    if (a == LocationAccess.granted && _lastSeen == null) {
      unawaited(DeviceLocation.lastSeen().then((p) => mounted ? setState(() => _lastSeen = p) : null));
    }
    if (a == LocationAccess.granted && !_r.active) {
      if (request && _r.following == null) _sport = await _lastSport();
      await _r.prepare(_sport);
    }
  }

  Future<Sport> _lastSport() async => Sport.parse(await ref.read(storeProvider).get('last-sport'));

  Future<void> _do(Future<void> Function() action) async {
    if (_busy) return;
    _busy = true;
    unawaited(HapticFeedback.mediumImpact());
    await attempt(context, action);
    _busy = false;
    if (mounted) setState(() {});
  }

  Future<void> _start() async {
    if (gpsWarning(_r.engine.signal(_r.now()), hasRoute: false) != null &&
        !await confirm(
          context,
          title: 'GPS is not ready',
          body:
              'Your route and distance are recorded only once GPS is precise. That can take a few minutes, and may '
              'not work indoors. Wait outdoors until it says "GPS good".',
          action: 'Start anyway',
          destructive: false,
        )) {
      return;
    }
    // The recording works without it, but the notification lets people see and return to it.
    await Permission.notification.request();
    await ref.read(storeProvider).put('last-sport', _sport.name);
    await _r.start(
      userId: ref.read(userIdProvider)!,
      title: defaultTitle(_sport, DateTime.now()),
      visibility: ref.read(meProvider).value?.defaultVisibility ?? 'followers',
    );
  }

  Future<void> _photo() async {
    if (_r.photos.length >= Recorder.maxPhotos) {
      return showMessage(context, 'An activity can have up to ${Recorder.maxPhotos} photos.');
    }
    await Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => CameraScreen(
          taken: _r.photos.length,
          limit: Recorder.maxPhotos,
          last: _r.photos.isEmpty ? null : File(_r.photos.last.file),
          onPhoto: (file) async {
            final at = _r.place;
            await _r.addPhoto(file.path, at: at);
            return at != null;
          },
        ),
      ),
    );
  }

  void _openPhoto(PendingPhoto photo) => showPhoto(
    context,
    FileImage(File(photo.file)),
    'Photo taken on this activity',
    onRemove: () => unawaited(attempt(context, () => _r.removePhoto(photo))),
  );

  List<List<LatLngPoint>> get _lines {
    final out = <List<LatLngPoint>>[];
    int? segment;
    for (final p in _r.engine.points) {
      if (p.segment != segment) {
        out.add([]);
        segment = p.segment;
      }
      out.last.add((lat: p.lat, lng: p.lng));
    }
    return out;
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors, active = _r.active;
    if (!active && _access != null && _access != LocationAccess.granted) {
      return Scaffold(
        appBar: AppBar(title: const Text('Record')),
        body: _AccessHelp(_access!, onRetry: () => _check(request: true)),
      );
    }
    final fix = _r.lastFix;
    final me = fix == null ? null : (lat: fix.lat, lng: fix.lng);
    final near = me ?? _lastSeen, route = _r.following;
    final warning = _r.phase == RecordPhase.recording
        ? gpsWarning(_r.engine.signal(_r.now()), hasRoute: _r.engine.points.isNotEmpty)
        : null;
    final pinned = [
      for (final p in _r.photos)
        if (p.place != null) p,
    ];
    return Scaffold(
      body: Column(
        children: [
          Expanded(
            child: Stack(
              children: [
                if (near == null && route == null)
                  Container(
                    color: c.raised,
                    alignment: Alignment.center,
                    child: Text('Finding your position', style: context.text.labelMedium),
                  )
                else
                  RouteMap(
                    lines: _lines,
                    // No dot until the phone knows where it is now.
                    markers: [
                      if (route != null && !active) (route.start, 'start'),
                      if (route != null) (route.end, 'end'),
                      if (me != null) (me, 'me'),
                    ],
                    planned: route?.route.lines ?? const [],
                    // Clear of the buttons on top of the map.
                    fitPadding: EdgeInsets.fromLTRB(48, 120 + MediaQuery.paddingOf(context).top, 88, 56),
                    // The whole route is shown until the start.
                    follow: route != null && !active ? null : near,
                    photos: [for (final p in pinned) p.place!],
                    onPhoto: (i) => _openPhoto(pinned[i]),
                  ),
                SafeArea(
                  child: Padding(
                    padding: const EdgeInsets.all(12),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        IconButton.filled(
                          tooltip: active ? 'Hide. Recording continues' : 'Close',
                          style: IconButton.styleFrom(
                            backgroundColor: c.surface,
                            foregroundColor: c.ink,
                            minimumSize: const Size.square(48),
                          ),
                          onPressed: () => context.pop(),
                          icon: Icon(active ? Icons.keyboard_arrow_down_rounded : Icons.close_rounded),
                        ),
                        const Spacer(),
                        Column(
                          crossAxisAlignment: CrossAxisAlignment.end,
                          children: [
                            SignalPill(signal: _r.engine.signal(_r.now()), accuracy: _r.engine.accuracy),
                            const SizedBox(height: 8),
                            IconButton.filled(
                              tooltip: 'Recording options',
                              style: IconButton.styleFrom(
                                backgroundColor: c.surface,
                                foregroundColor: c.ink,
                                minimumSize: const Size.square(48),
                              ),
                              onPressed: () => unawaited(showRecordOptions(context)),
                              icon: const Icon(Icons.tune_rounded),
                            ),
                            if (!active && route == null) ...[
                              const SizedBox(height: 8),
                              IconButton.filled(
                                tooltip: 'Follow a route',
                                style: IconButton.styleFrom(
                                  backgroundColor: c.surface,
                                  foregroundColor: c.ink,
                                  minimumSize: const Size.square(48),
                                ),
                                // Choosing one there opens a new record screen.
                                onPressed: () => context.pushReplacement('/routes'),
                                icon: const Icon(Icons.route_rounded),
                              ),
                            ],
                          ],
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
          Container(
            decoration: BoxDecoration(
              color: c.surface,
              border: Border(top: BorderSide(color: c.line)),
            ),
            child: SafeArea(
              top: false,
              child: Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 16),
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    if (_r.storageError != null)
                      const _Warning('Your phone could not save the latest points. Free up some storage.')
                    else if (active && _r.locationError != null)
                      const _Warning('Location is off. The clock is running, but distance is not being recorded.')
                    else if (warning != null)
                      _Warning(warning)
                    else if (_r.engine.autoPaused)
                      const AutoPausedNote(),
                    if (route != null)
                      RouteNote(
                        follower: route,
                        text: routeText(route, ref.watch(unitsProvider), recording: active, here: me),
                        onStop: () => _r.follow(null),
                      ),
                    active ? LiveStats(engine: _r.engine, now: _r.now(), units: ref.watch(unitsProvider)) : _picker(),
                    const SizedBox(height: 16),
                    _controls(),
                  ],
                ),
              ),
            ),
          ),
        ],
      ),
    );
  }

  Widget _picker() => Row(
    children: [
      for (final s in Sport.values)
        Expanded(
          child: Semantics(
            button: true,
            selected: s == _sport,
            child: InkWell(
              borderRadius: BorderRadius.circular(8),
              onTap: () {
                setState(() => _sport = s);
                unawaited(_r.prepare(s));
              },
              child: AnimatedContainer(
                duration: context.motion(150),
                margin: const EdgeInsets.symmetric(horizontal: 4),
                padding: const EdgeInsets.symmetric(vertical: 12),
                decoration: BoxDecoration(
                  color: s == _sport ? context.colors.raised : null,
                  borderRadius: BorderRadius.circular(8),
                  border: Border.all(
                    color: s == _sport ? context.colors.sport(s) : context.colors.line,
                    width: s == _sport ? 2 : 1,
                  ),
                ),
                child: Column(
                  children: [
                    Icon(sportIcon(s), color: s == _sport ? context.colors.sport(s) : context.colors.muted),
                    const SizedBox(height: 4),
                    Text(s.label, style: context.text.titleSmall),
                  ],
                ),
              ),
            ),
          ),
        ),
    ],
  );

  Widget _cameraButton() => _RoundButton(
    icon: Icons.photo_camera_rounded,
    label: _r.photos.isEmpty ? 'Photo' : 'Photo (${_r.photos.length})',
    onTap: () => _do(_photo),
    filled: false,
  );

  Widget _controls() => switch (_r.phase) {
    RecordPhase.recording => Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        _RoundButton(icon: Icons.pause_rounded, label: 'Pause', onTap: () => _do(_r.pause), pulse: true),
        _cameraButton(),
      ],
    ),
    RecordPhase.paused => Row(
      mainAxisAlignment: MainAxisAlignment.spaceEvenly,
      children: [
        _RoundButton(icon: Icons.play_arrow_rounded, label: 'Resume', onTap: () => _do(_r.resume)),
        _RoundButton(
          icon: Icons.flag_rounded,
          label: 'Finish',
          onTap: () => context.pushReplacement('/record/save'),
          filled: false,
        ),
        _cameraButton(),
      ],
    ),
    _ => _RoundButton(
      icon: Icons.play_arrow_rounded,
      label: _access == null ? 'Checking GPS' : 'Start',
      onTap: _access == LocationAccess.granted ? () => _do(_start) : null,
    ),
  };
}

/// Two rows of figures sized to be read at arm's length while moving.
class LiveStats extends StatelessWidget {
  const LiveStats({super.key, required this.engine, required this.now, required this.units});
  final TrackEngine engine;
  final int now;
  final Units units;

  @override
  Widget build(BuildContext context) {
    final speed = engine.currentSpeed(now), avg = engine.averageSpeed(now), foot = engine.sport.usesPace;
    final live = units.effort(engine.sport, speed, prefix: 'Current'), mean = units.effort(engine.sport, avg);
    return Column(
      children: [
        Row(
          children: [
            Expanded(
              flex: 5,
              child: Stat('Distance', units.distance(engine.distance), unit: units.distanceLabel, size: 56),
            ),
            const SizedBox(width: 12),
            Expanded(flex: 4, child: Stat('Time', formatDuration(engine.activeMs(now) / 1000), size: 44)),
          ],
        ),
        const SizedBox(height: 14),
        Row(
          children: [
            Expanded(child: Stat(live.label, live.value, unit: live.unit, size: 28)),
            Expanded(child: Stat(mean.label, mean.value, unit: mean.unit, size: 28)),
          ],
        ),
        const SizedBox(height: 12),
        Row(
          children: [
            Expanded(
              child: foot
                  ? Stat('Speed, avg ${units.speed(avg)}', units.speed(speed), unit: units.speedLabel, size: 22)
                  : Stat('Pace, avg ${units.pace(avg)}', units.pace(speed), unit: units.paceLabel, size: 22),
            ),
            Expanded(child: Stat('Climb', units.climb(engine.elevationGain), unit: units.climbLabel, size: 22)),
          ],
        ),
      ],
    );
  }
}

/// Says why the clock is standing still.
class AutoPausedNote extends StatelessWidget {
  const AutoPausedNote({super.key});

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          Icon(Icons.motion_photos_paused_outlined, size: 20, color: context.colors.voltInk),
          const SizedBox(width: 8),
          Expanded(child: Text('Auto-paused. The clock starts again when you move.', style: context.text.titleSmall)),
        ],
      ),
    ),
  );
}

class SignalPill extends StatelessWidget {
  const SignalPill({super.key, required this.signal, this.accuracy});
  final Signal signal;
  final double? accuracy;

  @override
  Widget build(BuildContext context) {
    final c = context.colors;
    final (icon, text, color) = switch (signal) {
      Signal.searching => (Icons.gps_not_fixed_rounded, 'Searching for GPS', c.muted),
      Signal.weak => (Icons.gps_not_fixed_rounded, 'Weak GPS', c.danger),
      Signal.fair => (Icons.gps_fixed_rounded, 'GPS fair', c.walk),
      Signal.good => (Icons.gps_fixed_rounded, 'GPS good', c.voltInk),
    };
    return Semantics(
      liveRegion: true,
      child: Container(
        padding: const EdgeInsets.symmetric(horizontal: 12, vertical: 8),
        decoration: BoxDecoration(
          color: c.surface,
          borderRadius: BorderRadius.circular(20),
          border: Border.all(color: c.line),
        ),
        child: Row(
          mainAxisSize: MainAxisSize.min,
          children: [
            Icon(icon, size: 16, color: color),
            const SizedBox(width: 6),
            Text(
              signal == Signal.searching || accuracy == null ? text : '$text, ±${accuracy!.round()} m',
              style: context.text.titleSmall,
            ),
          ],
        ),
      ),
    );
  }
}

class _RoundButton extends StatefulWidget {
  const _RoundButton({
    required this.icon,
    required this.label,
    required this.onTap,
    this.filled = true,
    this.pulse = false,
  });
  final IconData icon;
  final String label;
  final VoidCallback? onTap;
  final bool filled, pulse;
  @override
  State<_RoundButton> createState() => _RoundButtonState();
}

class _RoundButtonState extends State<_RoundButton> with SingleTickerProviderStateMixin {
  late final _c = AnimationController(vsync: this, duration: const Duration(milliseconds: 1600));

  @override
  void didChangeDependencies() {
    super.didChangeDependencies();
    if (widget.pulse && !MediaQuery.disableAnimationsOf(context)) unawaited(_c.repeat());
  }

  @override
  void dispose() {
    _c.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) {
    final c = context.colors, on = widget.onTap != null;
    return Semantics(
      button: true,
      enabled: on,
      label: widget.label,
      container: true,
      onTap: widget.onTap,
      excludeSemantics: true,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          CustomPaint(
            painter: widget.pulse ? _Pulse(_c, c.voltInk) : null,
            child: Material(
              color: !on ? c.raised : (widget.filled ? Palette.volt : c.ink),
              shape: const CircleBorder(),
              child: InkWell(
                customBorder: const CircleBorder(),
                onTap: widget.onTap,
                child: SizedBox.square(
                  dimension: 80,
                  child: Icon(
                    widget.icon,
                    size: 44,
                    color: !on ? c.muted : (widget.filled ? Palette.onVolt : c.ground),
                  ),
                ),
              ),
            ),
          ),
          const SizedBox(height: 8),
          Text(widget.label, style: context.text.titleSmall),
        ],
      ),
    );
  }
}

class _Pulse extends CustomPainter {
  _Pulse(this.t, this.color) : super(repaint: t);
  final Animation<double> t;
  final Color color;

  @override
  void paint(Canvas canvas, Size size) => canvas.drawCircle(
    size.center(Offset.zero),
    size.width / 2 + 16 * t.value,
    Paint()..color = color.withValues(alpha: .35 * (1 - t.value)),
  );

  @override
  bool shouldRepaint(_Pulse old) => false;
}

class _Warning extends StatelessWidget {
  const _Warning(this.text);
  final String text;

  @override
  Widget build(BuildContext context) => Semantics(
    liveRegion: true,
    child: Padding(
      padding: const EdgeInsets.only(bottom: 12),
      child: Row(
        children: [
          Icon(Icons.warning_amber_rounded, color: context.colors.danger),
          const SizedBox(width: 8),
          Expanded(
            child: Text(text, style: context.text.bodyMedium!.copyWith(color: context.colors.danger)),
          ),
        ],
      ),
    ),
  );
}

class _AccessHelp extends StatelessWidget {
  const _AccessHelp(this.access, {required this.onRetry});
  final LocationAccess access;
  final VoidCallback onRetry;

  @override
  Widget build(BuildContext context) => switch (access) {
    LocationAccess.serviceOff => const Notice(
      icon: Icons.location_disabled_rounded,
      title: 'Location is switched off',
      body: 'Turn on location for this phone to record your route and distance.',
      action: 'Open location settings',
      onAction: Geolocator.openLocationSettings,
    ),
    LocationAccess.blocked => const Notice(
      icon: Icons.location_off_rounded,
      title: 'Paceon cannot use your location',
      body: 'Allow location in the app settings to record activities. Everything else works without it.',
      action: 'Open app settings',
      onAction: Geolocator.openAppSettings,
    ),
    LocationAccess.approximate => const Notice(
      icon: Icons.blur_on_rounded,
      title: 'Precise location is off',
      body: 'An approximate position is too coarse to measure distance. Turn on precise location in the app settings.',
      action: 'Open app settings',
      onAction: Geolocator.openAppSettings,
    ),
    _ => Notice(
      icon: Icons.location_on_outlined,
      title: 'Paceon needs your location',
      body: 'It is used only while you record, to measure your route, distance and pace.',
      action: 'Allow location',
      onAction: onRetry,
    ),
  };
}
