import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:camera/camera.dart';
import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:uuid/uuid.dart';

import '../../core/widgets/ui.dart';
import 'photo_intake.dart';

const _yellow = Color(0xFFFFD60A);

/// A camera that stays open for several photos. Each one is handed over as soon as it is taken.
class CameraScreen extends StatefulWidget {
  const CameraScreen({super.key, required this.taken, required this.limit, required this.onPhoto, this.last});
  final int taken, limit;
  final File? last;

  /// Stores the photo. Returns whether it got a place on the map.
  final Future<bool> Function(File photo) onPhoto;

  @override
  State<CameraScreen> createState() => _CameraState();
}

class _CameraState extends State<CameraScreen> with WidgetsBindingObserver {
  List<CameraDescription> _cameras = const [];
  CameraController? _camera;
  int _selected = 0;
  bool _opening = false, _busy = false, _blink = false;
  double _zoom = 1, _minZoom = 1, _maxZoom = 1, _pinchFrom = 1;
  FlashMode _flash = FlashMode.auto;
  Offset? _focus;
  String? _error, _note;
  bool _denied = false;
  Timer? _noteTimer, _focusTimer;
  late int _taken = widget.taken;
  late File? _last = widget.last;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addObserver(this);
    unawaited(SystemChrome.setPreferredOrientations([DeviceOrientation.portraitUp]));
    unawaited(_open());
  }

  @override
  void dispose() {
    WidgetsBinding.instance.removeObserver(this);
    unawaited(SystemChrome.setPreferredOrientations([]));
    _noteTimer?.cancel();
    _focusTimer?.cancel();
    unawaited(_camera?.dispose());
    super.dispose();
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.inactive || state == AppLifecycleState.paused) {
      // Other apps cannot use the camera while this one holds it.
      final camera = _camera;
      if (camera == null || _opening) return;
      setState(() => _camera = null);
      unawaited(camera.dispose());
    } else if (state == AppLifecycleState.resumed) {
      unawaited(_resume());
    }
  }

  Future<void> _resume() async {
    if (_camera != null || _opening) return;
    // After a refusal, look again only once it is allowed in settings. Asking at once would nag.
    if (_denied && !await Permission.camera.isGranted) return;
    if (mounted) await _open();
  }

  Future<void> _open() async {
    if (_opening) return;
    _opening = true;
    CameraController? next;
    try {
      if (_cameras.isEmpty) {
        final all = await availableCameras();
        // One camera for each side. The back camera switches lenses itself when zooming.
        _cameras = [
          for (final side in [CameraLensDirection.back, CameraLensDirection.front, CameraLensDirection.external])
            ?all.where((c) => c.lensDirection == side).firstOrNull,
        ];
      }
      if (_cameras.isEmpty) throw CameraException('none', 'No camera');
      next = CameraController(
        _cameras[_selected],
        ResolutionPreset.veryHigh,
        enableAudio: false,
        imageFormatGroup: ImageFormatGroup.jpeg,
      );
      await next.initialize();
      final low = await next.getMinZoomLevel(), high = await next.getMaxZoomLevel();
      await _applyFlash(next);
      if (!mounted) {
        await next.dispose();
        return;
      }
      setState(() {
        _camera = next;
        _minZoom = low;
        _maxZoom = high;
        _zoom = 1.0.clamp(low, high);
        _error = null;
        _denied = false;
      });
    } on CameraException catch (e) {
      debugPrint('Camera: ${e.code}');
      unawaited(next?.dispose());
      if (!mounted) return;
      setState(() {
        _denied = e.code.startsWith('CameraAccess');
        _error = _denied
            ? 'Allow the camera for Paceon in your phone settings to take photos.'
            : 'The camera could not be opened. Another app may be using it.';
      });
    } finally {
      _opening = false;
    }
  }

  /// Front cameras often have no flash.
  Future<void> _applyFlash(CameraController camera) async {
    try {
      await camera.setFlashMode(_flash);
    } on CameraException {
      _flash = FlashMode.off;
    }
  }

  Future<void> _flip() async {
    final old = _camera;
    if (old == null || _busy || _opening || _cameras.length < 2) return;
    setState(() {
      _camera = null;
      _focus = null;
    });
    await old.dispose();
    _selected = (_selected + 1) % _cameras.length;
    if (mounted) await _open();
  }

  Future<void> _nextFlash() async {
    const order = [FlashMode.auto, FlashMode.always, FlashMode.off];
    _flash = order[(order.indexOf(_flash) + 1) % order.length];
    final camera = _camera;
    if (camera != null) await _applyFlash(camera);
    if (mounted) setState(() {});
  }

  void _setZoom(double value) {
    final z = value.clamp(_minZoom, _maxZoom);
    setState(() => _zoom = z);
    unawaited(_camera?.setZoomLevel(z).catchError((Object _) {}));
  }

  Future<void> _focusAt(Offset point) async {
    final camera = _camera;
    if (camera == null) return;
    setState(() => _focus = point);
    _focusTimer?.cancel();
    _focusTimer = Timer(const Duration(seconds: 2), () => setState(() => _focus = null));
    try {
      await camera.setFocusPoint(point);
      await camera.setExposurePoint(point);
    } on CameraException {
      // Cameras with a fixed focus.
    }
  }

  void _say(String text) {
    setState(() => _note = text);
    _noteTimer?.cancel();
    _noteTimer = Timer(const Duration(seconds: 3), () => setState(() => _note = null));
  }

  Future<void> _shoot() async {
    final camera = _camera;
    if (camera == null || _busy) return;
    if (_taken >= widget.limit) return _say('That is all ${widget.limit} photos for this activity');
    setState(() => _busy = true);
    unawaited(HapticFeedback.lightImpact());
    try {
      final shot = await camera.takePicture();
      if (mounted) {
        setState(() => _blink = true);
        Timer(const Duration(milliseconds: 90), () => mounted ? setState(() => _blink = false) : null);
      }
      final file = await keepPhoto(shot, const Uuid().v4());
      final original = File(shot.path);
      if (original.existsSync()) original.deleteSync();
      if (file == null) throw const FormatException('Not a photo');
      final pinned = await widget.onPhoto(file);
      if (!mounted) return;
      setState(() {
        _taken++;
        _last = file;
      });
      _say(pinned ? 'Pinned on your route' : 'Saved without a pin: GPS is weak');
    } catch (e) {
      debugPrint('Photo not taken: $e');
      if (mounted) _say('The photo was not saved. Try again.');
    } finally {
      if (mounted) setState(() => _busy = false);
    }
  }

  @override
  Widget build(BuildContext context) {
    final camera = _camera, error = _error, last = _last;
    return AnnotatedRegion<SystemUiOverlayStyle>(
      value: SystemUiOverlayStyle.light,
      child: Scaffold(
        backgroundColor: Colors.black,
        body: Stack(
          fit: StackFit.expand,
          children: [
            if (camera != null)
              Align(
                alignment: Alignment.topCenter,
                child: CameraPreview(camera, child: _touch()),
              )
            else if (error != null)
              Center(
                child: Padding(
                  padding: const EdgeInsets.all(32),
                  child: Column(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(
                        error,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: Colors.white, fontSize: 16),
                      ),
                      const SizedBox(height: 16),
                      TextButton(
                        style: TextButton.styleFrom(foregroundColor: _yellow),
                        onPressed: _denied ? openAppSettings : _open,
                        child: Text(_denied ? 'Open settings' : 'Try again'),
                      ),
                    ],
                  ),
                ),
              ),
            if (_blink) const ColoredBox(color: Colors.black),
            CameraControls(
              ready: camera != null && !_busy,
              flash: _flash,
              zooms: camera == null ? const [] : zoomSteps(_minZoom, _maxZoom),
              zoom: _zoom,
              note: _note,
              count: '$_taken/${widget.limit}',
              last: last == null ? null : FileImage(last),
              onDone: () => Navigator.pop(context),
              onFlash: _nextFlash,
              onZoom: _setZoom,
              onShutter: _shoot,
              onFlip: _cameras.length < 2 ? null : _flip,
              onLast: last == null ? null : () => showPhoto(context, FileImage(last), 'Last photo'),
            ),
          ],
        ),
      ),
    );
  }

  /// Tap to focus, pinch to zoom.
  Widget _touch() => LayoutBuilder(
    builder: (_, box) => GestureDetector(
      behavior: HitTestBehavior.opaque,
      onTapUp: (d) => _focusAt(
        Offset(
          (d.localPosition.dx / box.maxWidth).clamp(0.0, 1.0),
          (d.localPosition.dy / box.maxHeight).clamp(0.0, 1.0),
        ),
      ),
      onScaleStart: (_) => _pinchFrom = _zoom,
      onScaleUpdate: (d) => d.pointerCount > 1 ? _setZoom(_pinchFrom * d.scale) : null,
      child: Stack(
        children: [
          if (_focus case final f?)
            Positioned(
              left: f.dx * box.maxWidth - 36,
              top: f.dy * box.maxHeight - 36,
              child: Container(
                width: 72,
                height: 72,
                decoration: BoxDecoration(border: Border.all(color: _yellow, width: 1.5)),
              ),
            ),
        ],
      ),
    ),
  );
}

/// The zoom buttons to offer: the widest view, 1x and 2x, as far as the camera has them.
List<double> zoomSteps(double min, double max) => [if (min < 0.95) min, if (min <= 1) 1, if (max >= 2) 2];

/// Buttons laid out like the iPhone camera: flash and Done above, zoom over the shutter, the last
/// photo on the left and the camera switch on the right.
class CameraControls extends StatelessWidget {
  const CameraControls({
    super.key,
    required this.ready,
    required this.flash,
    required this.zooms,
    required this.zoom,
    required this.count,
    required this.onDone,
    required this.onFlash,
    required this.onZoom,
    required this.onShutter,
    this.onFlip,
    this.onLast,
    this.last,
    this.note,
  });
  final bool ready;
  final FlashMode flash;
  final List<double> zooms;
  final double zoom;
  final String count;
  final String? note;
  final ImageProvider? last;
  final VoidCallback onDone, onFlash, onShutter;
  final VoidCallback? onFlip, onLast;
  final ValueChanged<double> onZoom;

  @override
  Widget build(BuildContext context) {
    final (flashIcon, flashLabel) = switch (flash) {
      FlashMode.off => (Icons.flash_off_rounded, 'Flash off'),
      FlashMode.auto => (Icons.flash_auto_rounded, 'Flash automatic'),
      _ => (Icons.flash_on_rounded, 'Flash on'),
    };
    return SafeArea(
      child: Column(
        children: [
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 8),
            child: Row(
              children: [
                IconButton(
                  tooltip: flashLabel,
                  style: IconButton.styleFrom(
                    backgroundColor: Colors.black38,
                    foregroundColor: flash == FlashMode.always ? _yellow : Colors.white,
                    minimumSize: const Size.square(48),
                  ),
                  onPressed: onFlash,
                  icon: Icon(flashIcon),
                ),
                const Spacer(),
                TextButton(
                  style: TextButton.styleFrom(
                    backgroundColor: Colors.black38,
                    foregroundColor: _yellow,
                    minimumSize: const Size(64, 48),
                  ),
                  onPressed: onDone,
                  child: const Text('Done'),
                ),
              ],
            ),
          ),
          if (note != null)
            Semantics(
              liveRegion: true,
              child: Container(
                margin: const EdgeInsets.only(top: 12),
                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 8),
                decoration: BoxDecoration(color: Colors.black54, borderRadius: BorderRadius.circular(20)),
                child: Text(note!, style: const TextStyle(color: Colors.white, fontSize: 14)),
              ),
            ),
          const Spacer(),
          if (zooms.length > 1)
            Container(
              padding: const EdgeInsets.symmetric(horizontal: 4),
              decoration: BoxDecoration(color: Colors.black26, borderRadius: BorderRadius.circular(28)),
              child: Row(mainAxisSize: MainAxisSize.min, children: [for (final z in zooms) _zoomButton(z)]),
            ),
          Container(
            margin: const EdgeInsets.only(top: 12),
            padding: const EdgeInsets.fromLTRB(28, 10, 28, 20),
            color: Colors.black45,
            child: Column(
              children: [
                Text(
                  'PHOTO  $count',
                  style: const TextStyle(color: _yellow, fontSize: 13, fontWeight: FontWeight.w600, letterSpacing: .5),
                ),
                const SizedBox(height: 14),
                Row(
                  mainAxisAlignment: MainAxisAlignment.spaceBetween,
                  children: [
                    SizedBox.square(
                      dimension: 52,
                      child: last == null
                          ? null
                          : Semantics(
                              button: true,
                              label: 'Last photo',
                              child: GestureDetector(
                                onTap: onLast,
                                child: ClipRRect(
                                  borderRadius: BorderRadius.circular(8),
                                  child: Image(
                                    image: ResizeImage(last!, width: 156),
                                    fit: BoxFit.cover,
                                    gaplessPlayback: true,
                                    excludeFromSemantics: true,
                                  ),
                                ),
                              ),
                            ),
                    ),
                    _Shutter(onTap: ready ? onShutter : null),
                    SizedBox.square(
                      dimension: 52,
                      child: onFlip == null
                          ? null
                          : IconButton(
                              tooltip: 'Switch camera',
                              style: IconButton.styleFrom(
                                backgroundColor: Colors.white24,
                                foregroundColor: Colors.white,
                              ),
                              onPressed: onFlip,
                              icon: const Icon(Icons.cameraswitch_outlined, size: 26),
                            ),
                    ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }

  Widget _zoomButton(double z) {
    // The nearest step below the current zoom is lit, and shows the exact value.
    final below = zooms.where((s) => s <= zoom + .01);
    final on = z == (below.isEmpty ? zooms.first : below.reduce(math.max));
    String text(double v) =>
        (v % 1 < .05 ? v.toStringAsFixed(0) : v.toStringAsFixed(1)).replaceFirst(RegExp(r'^0\.'), '.');
    return Semantics(
      button: true,
      selected: on,
      label: 'Zoom ${z.toStringAsFixed(1)}',
      excludeSemantics: true,
      onTap: () => onZoom(z),
      child: GestureDetector(
        behavior: HitTestBehavior.opaque,
        onTap: () => onZoom(z),
        child: SizedBox.square(
          dimension: 48,
          child: Center(
            child: AnimatedContainer(
              duration: const Duration(milliseconds: 150),
              width: on ? 40 : 30,
              height: on ? 40 : 30,
              alignment: Alignment.center,
              decoration: const BoxDecoration(color: Colors.black54, shape: BoxShape.circle),
              child: Text(
                on ? '${text(zoom)}×' : text(z),
                textScaler: TextScaler.noScaling,
                style: TextStyle(color: on ? _yellow : Colors.white, fontSize: 12, fontWeight: FontWeight.w600),
              ),
            ),
          ),
        ),
      ),
    );
  }
}

class _Shutter extends StatefulWidget {
  const _Shutter({required this.onTap});
  final VoidCallback? onTap;
  @override
  State<_Shutter> createState() => _ShutterState();
}

class _ShutterState extends State<_Shutter> {
  bool _down = false;

  @override
  Widget build(BuildContext context) => Semantics(
    button: true,
    enabled: widget.onTap != null,
    label: 'Take photo',
    onTap: widget.onTap,
    child: GestureDetector(
      excludeFromSemantics: true,
      onTapDown: (_) => setState(() => _down = true),
      onTapCancel: () => setState(() => _down = false),
      onTapUp: (_) => setState(() => _down = false),
      onTap: widget.onTap,
      child: Container(
        width: 76,
        height: 76,
        padding: const EdgeInsets.all(4),
        decoration: BoxDecoration(
          shape: BoxShape.circle,
          border: Border.all(color: Colors.white, width: 4),
        ),
        child: AnimatedScale(
          scale: _down ? .86 : 1,
          duration: const Duration(milliseconds: 90),
          child: DecoratedBox(
            decoration: BoxDecoration(
              color: widget.onTap == null ? Colors.white60 : Colors.white,
              shape: BoxShape.circle,
            ),
          ),
        ),
      ),
    ),
  );
}
