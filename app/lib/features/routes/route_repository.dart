import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/providers.dart';
import '../../core/sport.dart';
import '../record/engine/geo.dart';
import '../record/engine/track.dart';

class SavedRoute {
  SavedRoute.fromJson(Map<String, dynamic> j)
    : id = j['id'],
      ownerId = j['owner_id'],
      name = j['name'],
      description = j['description'],
      sport = Sport.parse(j['sport']),
      distance = (j['distance_m'] as num).toDouble(),
      climb = (j['elevation_gain_m'] as num?)?.toDouble(),
      profile = [
        for (final p in j['elevation_profile'] ?? const [])
          (metres: (p[0] as num).toDouble(), altitude: (p[1] as num).toDouble()),
      ],
      polylines = List<String>.from(j['polylines']),
      isPublic = j['is_public'],
      ownerName = j['display_name'],
      difficulty = j['difficulty'],
      saved = j['saved'];
  final String id, ownerId, name, description, ownerName;
  final Sport sport;
  final double distance;
  final double? climb;
  final List<({double metres, double altitude})> profile;
  final List<String> polylines;
  final bool isPublic, saved;

  /// easy, moderate or hard. Null without elevation data.
  final String? difficulty;
}

class RouteRepository {
  RouteRepository(this.db, this.me);
  final SupabaseClient db;
  final String me;

  static List<SavedRoute> _list(dynamic rows) => [for (final r in rows) SavedRoute.fromJson(r)];

  Future<List<SavedRoute>> discover({
    LatLngPoint? near,
    double radius = 25000,
    Sport? sport,
    double min = 0,
    double? max,
    required int offset,
  }) async => _list(
    await db.rpc(
      'discover_routes',
      params: {
        'p_lat': near?.lat,
        'p_lng': near?.lng,
        'p_radius_m': radius,
        'p_sport': sport?.name,
        'p_min_m': min,
        'p_max_m': max, //
        'p_limit': 20, 'p_offset': offset,
      },
    ),
  );
  Future<List<SavedRoute>> mine() async =>
      _list(await db.from('route_cards').select().eq('owner_id', me).order('created_at', ascending: false));
  Future<List<SavedRoute>> favourites() async =>
      _list(await db.from('route_cards').select().eq('saved', true).order('created_at', ascending: false));
  Future<SavedRoute?> byId(String id) async {
    final r = await db.from('route_cards').select().eq('id', id).maybeSingle();
    return r == null ? null : SavedRoute.fromJson(r);
  }

  Future<String> create({
    required String name,
    String description = '',
    required Sport sport,
    required bool public,
    String? activityId,
    List<LatLngPoint>? points,
  }) async => await db.rpc(
    'create_route',
    params: {
      'p_name': name.trim(),
      'p_description': description.trim(),
      'p_sport': sport.name,
      'p_public': public,
      'p_activity': activityId, //
      'p_points': points == null
          ? null
          : [
              for (final p in points) [p.lat, p.lng],
            ],
    },
  );

  Future<void> setSaved(String id, bool saved) => saved
      ? db.from('saved_routes').insert({'route_id': id})
      : db.from('saved_routes').delete().eq('route_id', id).eq('user_id', me);
  Future<void> delete(String id) => db.from('routes').delete().eq('id', id);

  /// Your own exact points, for GPX export. Empty for anyone else's activity.
  Future<List<TrackPoint>> gpsPoints(String activityId) async => [
    for (final p in await db.rpc<dynamic>('my_track', params: {'p_activity': activityId})) TrackPoint.fromWire(p),
  ];
}

final routeRepository = Provider<RouteRepository>(
  (ref) => RouteRepository(ref.watch(supabaseProvider), ref.watch(userIdProvider) ?? ''),
);
final routeProvider = FutureProvider.autoDispose.family<SavedRoute?, String>(
  (ref, id) => ref.watch(routeRepository).byId(id),
);
final myRoutesProvider = FutureProvider.autoDispose<List<SavedRoute>>((ref) => ref.watch(routeRepository).mine());
final favouriteRoutesProvider = FutureProvider.autoDispose<List<SavedRoute>>(
  (ref) => ref.watch(routeRepository).favourites(),
);
