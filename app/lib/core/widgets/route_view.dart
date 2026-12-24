import 'dart:async';
import 'dart:math' as math;
import 'dart:ui' as ui;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import '../../features/record/engine/geo.dart';
import '../map_type.dart';
import '../theme.dart';

/// The shape of a route, drawn without map tiles. Cheap enough for a scrolling feed and
/// available offline.
class RoutePreview extends StatelessWidget {
  const RoutePreview({super.key, required this.polylines, required this.color, this.height = 160, this.empty});
  final List<String> polylines;
  final Color color;
  final double height;

  /// Shown when there is no route.
  final String? empty;

  @override
  Widget build(BuildContext context) => Container(
    height: height,
    width: double.infinity,
    color: context.colors.raised,
    child: polylines.isEmpty
        ? Center(
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 24),
              child: Text(empty ?? 'No route to show', style: context.text.labelMedium, textAlign: TextAlign.center),
            ),
          )
        : Semantics(
            label: 'Route shape',
            child: CustomPaint(
              painter: _RoutePainter([for (final p in polylines) decodePolyline(p)], color, context.colors.line),
            ),
          ),
  );
}

class _RoutePainter extends CustomPainter {
  _RoutePainter(this.lines, this.color, this.grid);
  final List<List<LatLngPoint>> lines;
  final Color color, grid;

  @override
  void paint(Canvas canvas, Size size) {
    final all = lines.expand((l) => l);
    if (all.isEmpty) return;
    var south = 90.0, north = -90.0, west = 180.0, east = -180.0;
    for (final p in all) {
      south = math.min(south, p.lat);
      north = math.max(north, p.lat);
      west = math.min(west, p.lng);
      east = math.max(east, p.lng);
    }
    final squash = math.cos((south + north) / 2 * math.pi / 180);
    final w = math.max((east - west) * squash, 1e-6), h = math.max(north - south, 1e-6);
    const pad = 22.0;
    final scale = math.min((size.width - pad * 2) / w, (size.height - pad * 2) / h);
    final dx = (size.width - w * scale) / 2, dy = (size.height - h * scale) / 2;
    Offset at(LatLngPoint p) => Offset(dx + (p.lng - west) * squash * scale, dy + (north - p.lat) * scale);

    final gridPaint = Paint()
      ..color = grid
      ..strokeWidth = 1;
    for (var x = size.width % 40 / 2; x < size.width; x += 40) {
      canvas.drawLine(Offset(x, 0), Offset(x, size.height), gridPaint);
    }
    for (var y = size.height % 40 / 2; y < size.height; y += 40) {
      canvas.drawLine(Offset(0, y), Offset(size.width, y), gridPaint);
    }
    final stroke = Paint()
      ..color = color
      ..style = PaintingStyle.stroke
      ..strokeWidth = 4
      ..strokeCap = StrokeCap.round
      ..strokeJoin = StrokeJoin.round;
    for (final l in lines) {
      if (l.isNotEmpty) canvas.drawPath(Path()..addPolygon(l.map(at).toList(), false), stroke);
    }
  }

  @override
  bool shouldRepaint(_RoutePainter old) => !identical(old.lines, lines) || old.color != color || old.grid != grid;
}

String hexColor(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

Map<String, dynamic> linesGeoJson(List<List<LatLngPoint>> lines) => {
  'type': 'FeatureCollection',
  'features': [
    for (final l in lines)
      if (l.length > 1)
        {
          'type': 'Feature',
          'properties': <String, dynamic>{},
          'geometry': {
            'type': 'LineString',
            'coordinates': [
              for (final p in l) [p.lng, p.lat],
            ],
          },
        },
  ],
};

Map<String, dynamic> pointsGeoJson(List<(LatLngPoint, String)> points) => {
  'type': 'FeatureCollection',
  'features': [
    for (final (p, kind) in points)
      {
        'type': 'Feature',
        'properties': {'kind': kind},
        'geometry': {
          'type': 'Point',
          'coordinates': [p.lng, p.lat],
        },
      },
  ],
};

/// Photo places. Each feature's id is its position in the list.
Map<String, dynamic> photosGeoJson(List<LatLngPoint> photos) => {
  'type': 'FeatureCollection',
  'features': [
    for (final (i, p) in photos.indexed)
      {
        'type': 'Feature',
        'id': i,
        'properties': <String, dynamic>{},
        'geometry': {
          'type': 'Point',
          'coordinates': [p.lng, p.lat],
        },
      },
  ],
};

/// A round camera badge with a point at the bottom, as a PNG for the map.
Future<Uint8List> photoPin(Color fill, Color icon, double ratio) async {
  const width = 40.0, height = 48.0, centre = Offset(20, 20);
  final recorder = ui.PictureRecorder(), canvas = Canvas(recorder)..scale(ratio);
  final shape = Path.combine(
    PathOperation.union,
    Path()..addOval(Rect.fromCircle(center: centre, radius: 18)),
    Path()..addPolygon(const [Offset(11, 34), Offset(29, 34), Offset(20, 46)], true),
  );
  canvas
    ..drawPath(shape, Paint()..color = fill)
    ..drawPath(
      shape,
      Paint()
        ..color = icon
        ..style = PaintingStyle.stroke
        ..strokeWidth = 2,
    );
  const camera = Icons.photo_camera_rounded;
  final glyph = TextPainter(
    text: TextSpan(
      text: String.fromCharCode(camera.codePoint),
      style: TextStyle(fontFamily: camera.fontFamily, package: camera.fontPackage, fontSize: 22, color: icon),
    ),
    textDirection: TextDirection.ltr,
  )..layout();
  glyph.paint(canvas, centre - glyph.size.center(Offset.zero));
  final image = await recorder.endRecording().toImage((width * ratio).ceil(), (height * ratio).ceil());
  final bytes = await image.toByteData(format: ui.ImageByteFormat.png);
  image.dispose();
  return bytes!.buffer.asUint8List();
}

/// A MapLibre map showing route lines and markers. Marker kinds: start, end, me, tap.
class RouteMap extends ConsumerStatefulWidget {
  const RouteMap({
    super.key,
    required this.lines,
    this.markers = const [],
    this.planned = const [],
    this.photos = const [],
    this.onPhoto,
    this.follow,
    this.onTap,
    this.initial,
    this.inScrollView = false,
    this.fitPadding = const EdgeInsets.all(40),
  });
  final List<List<LatLngPoint>> lines;
  final List<(LatLngPoint, String)> markers;

  /// A route to follow, drawn under [lines].
  final List<List<LatLngPoint>> planned;

  /// Places marked with a camera. Tapping one calls [onPhoto] with its position in the list.
  final List<LatLngPoint> photos;
  final ValueChanged<int>? onPhoto;

  /// Keeps this position centred until the person moves the map.
  final LatLngPoint? follow;
  final ValueChanged<LatLngPoint>? onTap;
  final LatLngPoint? initial;
  final bool inScrollView;

  /// Kept free around the route when the whole of it is shown.
  final EdgeInsets fitPadding;

  @override
  ConsumerState<RouteMap> createState() => _RouteMapState();
}

class _RouteMapState extends ConsumerState<RouteMap> {
  MapLibreMapController? _map;
  bool _ready = false, _following = true, _moving = false, _fitted = false;
  bool _plannedDrawn = false, _zoomIn = false;

  /// Counts style loads, so work for a map type that was switched away from stops.
  int _load = 0;

  @override
  void didUpdateWidget(RouteMap old) {
    super.didUpdateWidget(old);
    if (!identical(old.planned, widget.planned)) _plannedDrawn = false;
    if (old.follow == null && widget.follow != null) _zoomIn = true;
    unawaited(_sync());
  }

  Future<void> _sync() async {
    final map = _map;
    if (map == null || !_ready) return;
    try {
      await map.setGeoJsonSource('route', linesGeoJson(widget.lines));
      await map.setGeoJsonSource('marks', pointsGeoJson(widget.markers));
      await map.setGeoJsonSource('photos', photosGeoJson(widget.photos));
      if (!_plannedDrawn) {
        _plannedDrawn = true;
        await map.setGeoJsonSource('planned', linesGeoJson(widget.planned));
      }
      final f = widget.follow;
      if (f != null && _following && !_moving) {
        _moving = true;
        await map.animateCamera(
          _zoomIn
              ? CameraUpdate.newLatLngZoom(LatLng(f.lat, f.lng), 16.5)
              : CameraUpdate.newLatLng(LatLng(f.lat, f.lng)),
          duration: const Duration(milliseconds: 600),
        );
        _zoomIn = false;
        _moving = false;
      }
    } catch (e) {
      // The platform view can disappear between frames. Nothing to repair.
      _moving = false;
      debugPrint('Map update skipped: $e');
    }
  }

  Future<void> _zoom(CameraUpdate change) async {
    final map = _map;
    if (map == null || !_ready) return;
    // Stops a new position from interrupting the zoom halfway.
    _moving = true;
    try {
      await map.animateCamera(change, duration: const Duration(milliseconds: 250));
    } catch (e) {
      debugPrint('Zoom skipped: $e');
    } finally {
      _moving = false;
    }
  }

  Future<void> _styleLoaded() async {
    final load = ++_load;
    try {
      await _addRoute();
    } catch (e) {
      // Happens when the map type changes again before this one is drawn.
      debugPrint('Route not drawn: $e');
      return;
    }
    if (!mounted || load != _load) return;
    setState(() => _ready = true);
    // Changing the map type keeps the view where it is.
    if (!_fitted) {
      _fitted = true;
      await _fit();
    }
    await _sync();
  }

  Future<void> _addRoute() async {
    final map = _map!,
        c = context.colors,
        line = hexColor(c.voltInk),
        ground = hexColor(c.ground),
        ink = hexColor(c.ink),
        danger = hexColor(c.danger),
        ratio = MediaQuery.devicePixelRatioOf(context);
    final pin = await photoPin(c.ink, c.ground, ratio);
    await map.addGeoJsonSource('route', linesGeoJson(widget.lines));
    await map.addGeoJsonSource('marks', pointsGeoJson(widget.markers));
    await map.addGeoJsonSource('photos', photosGeoJson(widget.photos));
    await map.addImage('photo-pin', pin, false, ratio);
    await map.addGeoJsonSource('planned', linesGeoJson(widget.planned));
    await map.addLineLayer(
      'planned',
      'planned-casing',
      const LineLayerProperties(lineColor: '#ffffff', lineWidth: 10, lineCap: 'round', lineJoin: 'round'),
    );
    await map.addLineLayer(
      'planned',
      'planned-line',
      LineLayerProperties(lineColor: hexColor(plannedRouteColor), lineWidth: 7, lineCap: 'round', lineJoin: 'round'),
    );
    await map.addLineLayer(
      'route',
      'route-casing',
      LineLayerProperties(lineColor: ground, lineWidth: 8, lineCap: 'round', lineJoin: 'round'),
    );
    await map.addLineLayer(
      'route',
      'route-line',
      LineLayerProperties(lineColor: line, lineWidth: 4.5, lineCap: 'round', lineJoin: 'round'),
    );
    await map.addCircleLayer(
      'marks',
      'marks-dots',
      CircleLayerProperties(
        // Your own dot is larger and ringed in white, unlike the start of a route.
        circleRadius: [
          'match',
          ['get', 'kind'],
          'me',
          9,
          7,
        ],
        circleColor: [
          'match',
          ['get', 'kind'],
          'start',
          line,
          'end',
          danger,
          'me',
          line,
          ink,
        ],
        circleStrokeColor: [
          'match',
          ['get', 'kind'],
          'me',
          '#ffffff',
          ground,
        ],
        circleStrokeWidth: 3,
      ),
    );
    await map.addSymbolLayer(
      'photos',
      'photo-pins',
      const SymbolLayerProperties(
        iconImage: 'photo-pin',
        iconAnchor: 'bottom',
        iconAllowOverlap: true,
        iconIgnorePlacement: true,
      ),
    );
  }

  Future<void> _fit() async {
    final all = [...widget.planned, ...widget.lines].expand((l) => l).toList();
    if (widget.follow != null || all.length < 2) return;
    final lats = all.map((p) => p.lat), lngs = all.map((p) => p.lng);
    await _map!.animateCamera(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(
          southwest: LatLng(lats.reduce(math.min), lngs.reduce(math.min)),
          northeast: LatLng(lats.reduce(math.max), lngs.reduce(math.max)),
        ),
        left: widget.fitPadding.left,
        right: widget.fitPadding.right,
        top: widget.fitPadding.top,
        bottom: widget.fitPadding.bottom,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    // The new style arrives without the route, which is then drawn again.
    ref.listen(mapTypeProvider, (old, now) {
      if (old?.value != null && old!.value != now.value) {
        _load++;
        setState(() => _ready = false);
      }
    });
    final type = ref.watch(mapTypeProvider).value;
    final start = widget.follow ?? widget.initial ?? [...widget.lines, ...widget.planned].expand((l) => l).firstOrNull;
    return Stack(
      children: [
        if (type != null)
          Listener(
            onPointerMove: (_) {
              if (widget.follow != null && _following) setState(() => _following = false);
            },
            child: MapLibreMap(
              key: ValueKey(context.isDark),
              styleString: type.style(dark: context.isDark),
              initialCameraPosition: CameraPosition(
                target: LatLng(start?.lat ?? 0, start?.lng ?? 20),
                zoom: start == null ? 1 : (widget.follow == null ? 15 : 16.5),
              ),
              onMapCreated: (c) {
                _map = c;
                c.onFeatureTapped.add((_, _, id, layer, _) {
                  final i = layer == 'photo-pins' ? double.tryParse(id)?.toInt() : null;
                  if (i != null && i < widget.photos.length) widget.onPhoto?.call(i);
                });
                _fitted = false;
                if (_ready) setState(() => _ready = false);
              },
              onStyleLoadedCallback: () => unawaited(_styleLoaded()),
              onMapClick: widget.onTap == null ? null : (_, p) => widget.onTap!((lat: p.latitude, lng: p.longitude)),
              tiltGesturesEnabled: false,
              compassEnabled: false,
              // Lets the map pan inside a scrolling page.
              gestureRecognizers: widget.inScrollView
                  ? {Factory<OneSequenceGestureRecognizer>(EagerGestureRecognizer.new)}
                  : const {},
            ),
          ),
        // Until the map has loaded, or with no signal, show the shape of the route.
        if (!_ready)
          Positioned.fill(
            child: IgnorePointer(
              child: ColoredBox(
                color: context.colors.raised,
                child: CustomPaint(
                  painter: _RoutePainter(
                    widget.lines.isEmpty ? widget.planned : widget.lines,
                    context.colors.voltInk,
                    context.colors.line,
                  ),
                ),
              ),
            ),
          ),
        // Required by the map providers. Always visible, and clear of the button on the right.
        Positioned(
          left: 6,
          right: 72,
          bottom: 6,
          child: IgnorePointer(
            child: Align(
              alignment: Alignment.bottomLeft,
              child: Container(
                padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
                decoration: BoxDecoration(
                  color: context.colors.surface.withValues(alpha: .85),
                  borderRadius: BorderRadius.circular(4),
                ),
                child: Text((type ?? MapType.street).credit, style: context.text.labelSmall!.copyWith(fontSize: 10)),
              ),
            ),
          ),
        ),
        Positioned.fill(
          child: Align(
            alignment: Alignment.centerRight,
            child: Padding(
              padding: const EdgeInsets.only(right: 12),
              child: Material(
                color: context.colors.surface,
                elevation: 2,
                borderRadius: BorderRadius.circular(12),
                clipBehavior: Clip.antiAlias,
                child: Column(
                  mainAxisSize: MainAxisSize.min,
                  children: [
                    IconButton(
                      tooltip: 'Map type',
                      color: context.colors.ink,
                      constraints: const BoxConstraints.tightFor(width: 48, height: 48),
                      onPressed: () => unawaited(showMapTypes(context)),
                      icon: const Icon(Icons.layers_outlined),
                    ),
                    for (final (label, icon, change) in [
                      ('Zoom in', Icons.add_rounded, CameraUpdate.zoomIn()),
                      ('Zoom out', Icons.remove_rounded, CameraUpdate.zoomOut()),
                    ])
                      IconButton(
                        tooltip: label,
                        color: context.colors.ink,
                        constraints: const BoxConstraints.tightFor(width: 48, height: 48),
                        onPressed: _ready ? () => unawaited(_zoom(change)) : null,
                        icon: Icon(icon),
                      ),
                  ],
                ),
              ),
            ),
          ),
        ),
        if (widget.follow != null && !_following)
          Positioned(
            right: 12,
            bottom: 12,
            child: IconButton.filled(
              tooltip: 'Centre on me',
              style: IconButton.styleFrom(
                backgroundColor: context.colors.surface,
                foregroundColor: context.colors.ink,
                minimumSize: const Size.square(48),
              ),
              onPressed: () {
                setState(() => _following = true);
                unawaited(_sync());
              },
              icon: const Icon(Icons.my_location_rounded),
            ),
          ),
      ],
    );
  }
}
