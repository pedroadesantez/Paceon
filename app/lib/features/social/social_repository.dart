import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/providers.dart';
import '../../core/sport.dart';

class Athlete {
  Athlete.fromJson(Map<String, dynamic> j)
    : id = j['id'],
      username = j['username'],
      name = j['display_name'],
      avatarPath = j['avatar_path'],
      isPrivate = j['is_private'] ?? false,
      isFollowing = j['is_following'] ?? false;
  final String id, username, name;
  final String? avatarPath;
  final bool isPrivate, isFollowing;
}

class Profile {
  Profile.fromJson(Map<String, dynamic> j)
    : id = j['id'],
      username = j['username'],
      name = j['display_name'],
      avatarPath = j['avatar_path'],
      bio = j['bio'],
      location = j['location'],
      goal = j['fitness_goal'],
      sports = [for (final s in j['preferred_sports']) Sport.parse(s)],
      isPrivate = j['is_private'],
      canView = j['can_view'],
      isFollowing = j['is_following'],
      followsMe = j['follows_me'],
      requested = j['requested'],
      followers = j['followers'],
      following = j['following'],
      activities = j['activities'],
      distanceM = (j['distance_m'] as num).toDouble(),
      durationS = (j['duration_s'] as num).toInt();
  final String id, username, name, bio, location, goal;
  final String? avatarPath;
  final List<Sport> sports;
  final bool isPrivate, canView, isFollowing, followsMe, requested;
  final int followers, following, activities, durationS;
  final double distanceM;
}

class SocialRepository {
  SocialRepository(this.db, this.me);
  final SupabaseClient db;
  final String me;

  static List<Athlete> _athletes(dynamic rows) => [for (final r in rows) Athlete.fromJson(r)];

  Future<Profile?> profile(String id) async {
    final p = await db.rpc('get_profile', params: {'p_id': id});
    return p == null ? null : Profile.fromJson(Map.from(p));
  }

  Future<List<Athlete>> search(String query, int offset) async =>
      _athletes(await db.rpc('search_athletes', params: {'p_query': query, 'p_limit': 20, 'p_offset': offset}));
  Future<List<Athlete>> connections(String user, String kind, int offset) async => _athletes(
    await db.rpc('list_connections', params: {'p_user': user, 'p_kind': kind, 'p_limit': 50, 'p_offset': offset}),
  );

  /// Returns `following` or `requested`.
  Future<String> follow(String id) async => await db.rpc('follow_user', params: {'p_user': id});
  Future<void> unfollow(String id) async {
    await db.from('followers').delete().eq('follower_id', me).eq('followee_id', id);
    await db.from('follow_requests').delete().eq('requester_id', me).eq('target_id', id);
  }

  Future<void> removeFollower(String id) => db.from('followers').delete().eq('follower_id', id).eq('followee_id', me);
  Future<List<Athlete>> requests() async => [
    for (final r
        in await db
            .from('follow_requests')
            .select('profiles!follow_requests_requester_id_fkey(id,username,display_name,avatar_path,is_private)')
            .eq('target_id', me)
            .order('created_at', ascending: false))
      Athlete.fromJson(r['profiles']),
  ];
  Future<void> respond(String requester, bool accept) =>
      db.rpc('respond_follow_request', params: {'p_requester': requester, 'p_accept': accept});

  Future<void> block(String id) => db.from('blocked_users').insert({'blocker_id': me, 'blocked_id': id});
  Future<void> unblock(String id) => db.from('blocked_users').delete().eq('blocker_id', me).eq('blocked_id', id);

  Future<List<Athlete>> blocked() async => _athletes(await db.rpc('list_blocked'));
}

final socialRepository = Provider<SocialRepository>(
  (ref) => SocialRepository(ref.watch(supabaseProvider), ref.watch(userIdProvider) ?? ''),
);

final profileProvider = FutureProvider.autoDispose.family<Profile?, String>((ref, id) {
  ref.watch(activityRevision);
  return ref.watch(socialRepository).profile(id);
});
final followRequestsProvider = FutureProvider.autoDispose<List<Athlete>>(
  (ref) => ref.watch(socialRepository).requests(),
);
final blockedProvider = FutureProvider.autoDispose<List<Athlete>>((ref) => ref.watch(socialRepository).blocked());
