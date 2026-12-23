import 'dart:async';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:material_ui/material_ui.dart';
import 'package:maplibre_gl/maplibre_gl.dart';

import '../../features/record/engine/geo.dart';
import '../config.dart';
import '../theme.dart';

/// The shape of a route, drawn without map tiles. Cheap enough for a scrolling feed and
/// available offline.
class RoutePreview extends StatelessWidget {
  const RoutePreview({super.key, required this.polylines, required this.color, this.height = 160});
  final List<String> polylines;
  final Color color;
  final double height;

  @override
  Widget build(BuildContext context) => Container(
    height: height,
    width: double.infinity,
    color: context.colors.raised,
    child: polylines.isEmpty
        ? Center(child: Text('No route to show', style: context.text.labelMedium))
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

String _hex(Color c) => '#${(c.toARGB32() & 0xFFFFFF).toRadixString(16).padLeft(6, '0')}';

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

/// A MapLibre map showing route lines and markers. Marker kinds: start, end, me, tap.
class RouteMap extends StatefulWidget {
  const RouteMap({
    super.key,
    required this.lines,
    this.markers = const [],
    this.follow,
    this.onTap,
    this.initial,
    this.inScrollView = false,
  });
  final List<List<LatLngPoint>> lines;
  final List<(LatLngPoint, String)> markers;

  /// Keeps this position centred until the person moves the map.
  final LatLngPoint? follow;
  final ValueChanged<LatLngPoint>? onTap;
  final LatLngPoint? initial;
  final bool inScrollView;

  @override
  State<RouteMap> createState() => _RouteMapState();
}

class _RouteMapState extends State<RouteMap> {
  MapLibreMapController? _map;
  bool _ready = false, _following = true, _moving = false;

  @override
  void didUpdateWidget(RouteMap old) {
    super.didUpdateWidget(old);
    unawaited(_sync());
  }

  Future<void> _sync() async {
    final map = _map;
    if (map == null || !_ready) return;
    try {
      await map.setGeoJsonSource('route', linesGeoJson(widget.lines));
      await map.setGeoJsonSource('marks', pointsGeoJson(widget.markers));
      final f = widget.follow;
      if (f != null && _following && !_moving) {
        _moving = true;
        await map.animateCamera(
          CameraUpdate.newLatLng(LatLng(f.lat, f.lng)),
          duration: const Duration(milliseconds: 600),
        );
        _moving = false;
      }
    } catch (e) {
      // The platform view can disappear between frames. Nothing to repair.
      _moving = false;
      debugPrint('Map update skipped: $e');
    }
  }

  Future<void> _styleLoaded() async {
    final map = _map!,
        c = context.colors,
        line = _hex(c.voltInk),
        ground = _hex(c.ground),
        ink = _hex(c.ink),
        danger = _hex(c.danger);
    await map.addGeoJsonSource('route', linesGeoJson(widget.lines));
    await map.addGeoJsonSource('marks', pointsGeoJson(widget.markers));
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
        circleRadius: 7,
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
        circleStrokeColor: ground,
        circleStrokeWidth: 3,
      ),
    );
    if (!mounted) return;
    setState(() => _ready = true);
    await _fit();
    await _sync();
  }

  Future<void> _fit() async {
    final all = widget.lines.expand((l) => l).toList();
    if (widget.follow != null || all.length < 2) return;
    final lats = all.map((p) => p.lat), lngs = all.map((p) => p.lng);
    await _map!.animateCamera(
      CameraUpdate.newLatLngBounds(
        LatLngBounds(
          southwest: LatLng(lats.reduce(math.min), lngs.reduce(math.min)),
          northeast: LatLng(lats.reduce(math.max), lngs.reduce(math.max)),
        ),
        left: 40,
        right: 40,
        top: 40,
        bottom: 40,
      ),
    );
  }

  @override
  Widget build(BuildContext context) {
    final start = widget.follow ?? widget.initial ?? widget.lines.expand((l) => l).firstOrNull;
    return Stack(
      children: [
        Listener(
          onPointerMove: (_) {
            if (widget.follow != null && _following) setState(() => _following = false);
          },
          child: MapLibreMap(
            key: ValueKey(context.isDark),
            styleString: context.isDark ? Config.mapStyleDark : Config.mapStyleLight,
            initialCameraPosition: CameraPosition(
              target: LatLng(start?.lat ?? 0, start?.lng ?? 20),
              zoom: start == null ? 1 : 15,
            ),
            onMapCreated: (c) {
              _map = c;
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
                child: CustomPaint(painter: _RoutePainter(widget.lines, context.colors.voltInk, context.colors.line)),
              ),
            ),
          ),
        // Required by OpenStreetMap and OpenFreeMap. Always visible.
        Positioned(
          left: 6,
          bottom: 6,
          child: IgnorePointer(
            child: Container(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
              decoration: BoxDecoration(
                color: context.colors.surface.withValues(alpha: .85),
                borderRadius: BorderRadius.circular(4),
              ),
              child: Text(
                'OpenFreeMap © OpenMapTiles, data © OpenStreetMap',
                style: context.text.labelSmall!.copyWith(fontSize: 10),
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
