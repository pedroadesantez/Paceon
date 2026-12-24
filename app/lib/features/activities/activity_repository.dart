import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/errors.dart';
import '../../core/providers.dart';
import '../../core/sport.dart';
import '../record/engine/geo.dart';
import '../sync/local_store.dart';
import 'activity.dart';

class Comment {
  Comment.fromJson(Map<String, dynamic> j)
    : id = j['id'],
      userId = j['user_id'],
      body = j['body'],
      createdAt = DateTime.parse(j['created_at']),
      edited = j['edited_at'] != null,
      name = j['profiles']['display_name'],
      avatarPath = j['profiles']['avatar_path'];
  final String id, userId, body, name;
  final String? avatarPath;
  final DateTime createdAt;
  final bool edited;
}

class ActivityRepository {
  ActivityRepository(this.db, this.store, this.userId);
  final SupabaseClient db;
  final LocalStore store;
  final String userId;
  static const pageSize = 20;

  static List<Activity> _list(dynamic rows) => [for (final r in rows) Activity.fromJson(r)];

  Future<List<Activity>> feed(List<Activity> loaded) async => _list(
    await db.rpc(
      'get_feed',
      params: {
        'p_before': loaded.lastOrNull?.startedAt.toIso8601String(),
        'p_before_id': loaded.lastOrNull?.id,
        'p_limit': pageSize,
      },
    ),
  );

  Future<List<Activity>> ofAthlete(String id, List<Activity> loaded) async => _list(
    await db
        .from('activity_cards')
        .select()
        .eq('user_id', id)
        .order('started_at')
        .range(loaded.length, loaded.length + pageSize - 1),
  );

  /// Your own history. The phone's copy answers first and works offline; the server refreshes it.
  Future<List<Activity>> refreshMine() async {
    final rows = <Map<String, dynamic>>[];
    for (var from = 0; ; from += 100) {
      final page = await db
          .from('activity_cards')
          .select()
          .eq('user_id', userId)
          .order('started_at')
          .range(from, from + 99);
      rows.addAll(page);
      if (page.length < 100) break;
    }
    for (final r in rows) {
      await store.cache(userId, r);
    }
    await store.keepOnly(userId, {for (final r in rows) r['id'] as String});
    return mine();
  }

  Future<List<Activity>> mine() async => _list(await store.cachedCards(userId));

  Future<Activity?> byId(String id) async {
    try {
      final row = await db.from('activity_cards').select().eq('id', id).maybeSingle();
      if (row == null) return null;
      if (row['user_id'] == userId) {
        await store.cache(userId, row);
        final own = await store.cachedCards(userId, id: id);
        return own.isEmpty ? null : Activity.fromJson(own.first);
      }
      return Activity.fromJson(row);
    } catch (e) {
      final own = await store.cachedCards(userId, id: id);
      if (own.isEmpty || !isOffline(e)) rethrow;
      return Activity.fromJson(own.first);
    }
  }

  /// The exact route. Only ever available for your own activities.
  Future<List<String>> exactRoute(String id) async {
    final saved = await store.cachedTrack(userId, id);
    if (saved != null) return saved;
    final row = await db.from('activity_tracks').select('polylines').eq('activity_id', id).maybeSingle();
    if (row == null) return const [];
    final track = List<String>.from(row['polylines'] ?? const []);
    await store.cacheTrack(userId, id, track);
    return track;
  }

  Future<void> setKudos(String id, bool give) => give
      ? db.from('kudos').insert({'activity_id': id})
      : db.from('kudos').delete().eq('activity_id', id).eq('user_id', userId);

  Future<List<Map<String, dynamic>>> kudos(String id) => db
      .from('kudos')
      .select('profiles!kudos_user_id_fkey(id,username,display_name,avatar_path)')
      .eq('activity_id', id)
      .order('created_at', ascending: false)
      .limit(100);

  Future<List<Comment>> comments(String id) async => [
    for (final r
        in await db
            .from('comments')
            .select('id,user_id,body,created_at,edited_at,profiles!comments_user_id_fkey(display_name,avatar_path)')
            .eq('activity_id', id)
            .order('created_at', ascending: true)
            .limit(200))
      Comment.fromJson(r),
  ];

  Future<void> addComment(String activityId, String body) =>
      db.from('comments').insert({'activity_id': activityId, 'body': body.trim()});
  Future<void> editComment(String id, String body) => db.from('comments').update({'body': body.trim()}).eq('id', id);
  Future<void> deleteComment(String id) => db.from('comments').delete().eq('id', id);

  Future<Map<String, String>> photoUrls(List<String> paths) async {
    if (paths.isEmpty) return const {};
    final urls = await db.storage.from('activity-photos').createSignedUrlsResult(paths, 3600);
    return {for (final u in urls.whereType<SignedUrlSuccess>()) u.path: u.signedUrl};
  }

  /// Where photos were taken, by path. The server leaves out places the viewer may not know.
  Future<Map<String, LatLngPoint>> photoPlaces(String activityId) async => {
    for (final r in await db.rpc('photo_places', params: {'p_activity': activityId}) as List)
      r['path'] as String: (lat: (r['lat'] as num).toDouble(), lng: (r['lng'] as num).toDouble()),
  };

  Future<void> deletePhoto(String path) async {
    await db.storage.from('activity-photos').remove([path]);
    await db.from('activity_photos').delete().eq('path', path);
  }

  Future<void> report(String type, String id, String reason, String details) =>
      db.from('reports').insert({'target_type': type, 'target_id': id, 'reason': reason, 'details': details.trim()});
}

final activityRepository = Provider<ActivityRepository>(
  (ref) => ActivityRepository(ref.watch(supabaseProvider), ref.watch(storeProvider), ref.watch(userIdProvider) ?? ''),
);

final activityProvider = FutureProvider.autoDispose.family<Activity?, String>((ref, id) {
  ref.watch(activityRevision);
  return ref.watch(activityRepository).byId(id);
});
final photoPlacesProvider = FutureProvider.autoDispose.family<Map<String, LatLngPoint>, String>((ref, id) {
  ref.watch(activityRevision);
  return ref.watch(activityRepository).photoPlaces(id);
});
final exactRouteProvider = FutureProvider.autoDispose.family<List<String>, String>(
  (ref, id) => ref.watch(activityRepository).exactRoute(id),
);
final commentsProvider = FutureProvider.autoDispose.family<List<Comment>, String>(
  (ref, id) => ref.watch(activityRepository).comments(id),
);

typedef History = ({List<Activity> saved, List<LocalRecording> waiting, bool stale});

/// Saved activities plus recordings still on the phone.
final historyProvider = StreamProvider.autoDispose<History>((ref) async* {
  ref.watch(activityRevision);
  final repo = ref.watch(activityRepository), store = ref.watch(storeProvider);
  final waiting = await store.notUploaded(repo.userId), cached = await repo.mine();
  if (cached.isNotEmpty || waiting.isNotEmpty) yield (saved: cached, waiting: waiting, stale: true);
  try {
    yield (saved: await repo.refreshMine(), waiting: waiting, stale: false);
  } catch (e) {
    if (!isOffline(e) || (cached.isEmpty && waiting.isEmpty)) rethrow;
  }
});

typedef HistoryFilter = ({Sport? sport, DateTime? from, DateTime? to});

List<Activity> filterHistory(List<Activity> all, HistoryFilter f) => [
  for (final a in all)
    if ((f.sport == null || a.sport == f.sport) &&
        (f.from == null || !a.startedAt.isBefore(f.from!)) &&
        (f.to == null || a.startedAt.isBefore(f.to!)))
      a,
];
