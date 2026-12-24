// Drives the app's own repositories against a running backend. Start one with
// `npm start` in supabase/local (or `supabase start`), then:
//   flutter test test/api --dart-define=API=http://127.0.0.1:54321
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_test/flutter_test.dart';
import 'package:paceon/core/db.dart';
import 'package:paceon/core/providers.dart' show settingsColumns;
import 'package:paceon/core/sport.dart';
import 'package:paceon/features/activities/activity_repository.dart';
import 'package:paceon/features/auth/auth_service.dart';
import 'package:paceon/features/challenges/challenge_screens.dart';
import 'package:paceon/features/record/engine/geo.dart';
import 'package:paceon/features/record/engine/track.dart';
import 'package:paceon/features/routes/route_repository.dart';
import 'package:paceon/features/social/notifications_screen.dart';
import 'package:paceon/features/social/social_repository.dart';
import 'package:paceon/features/sync/local_store.dart';
import 'package:paceon/features/sync/supabase_gateway.dart';
import 'package:paceon/features/sync/sync_engine.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

const api = String.fromEnvironment('API');

class Phone {
  Phone(this.db, this.store, this.id, this.name);
  final SupabaseClient db;
  final LocalStore store;
  final String id, name;
  late final sync = SyncEngine(store, SupabaseGateway(db));
  late final activities = ActivityRepository(db, store, id);
  late final social = SocialRepository(db, id);
  late final routes = RouteRepository(db, id);
  late final auth = AuthService(db.auth);

  static Future<Phone> signUp(String name) async {
    final db = SupabaseClient(
      api,
      'local-publishable-key',
      authOptions: const AuthClientOptions(autoRefreshToken: false, authFlowType: AuthFlowType.implicit),
    );
    final auth = AuthService(db.auth),
        unique = '$name${DateTime.now().microsecondsSinceEpoch % 100000000}',
        email = '$unique@example.com';
    await auth.signUp(email, 'passw0rd1');
    await expectLater(
      auth.signIn(email, 'passw0rd1'),
      throwsA(isA<AuthException>().having((e) => e.code, 'code', 'email_not_confirmed')),
    );
    await expectLater(auth.verifySignUp(email, '000000'), throwsA(isA<AuthException>()));
    await auth.verifySignUp(email, '123456');
    await auth.signOut();
    await auth.signIn(email, 'passw0rd1');
    final id = db.auth.currentUser!.id;
    await db.from('profiles').insert({
      'id': id,
      'username': unique,
      'display_name': name,
      'preferred_sports': ['run', 'hike'],
    });
    return Phone(db, await LocalStore.open(databaseFactoryFfiNoIsolate, inMemoryDatabasePath), id, unique);
  }

  /// Records on the phone and uploads the way the app does.
  Future<String> record({
    double km = 3,
    int daysAgo = 0,
    String visibility = 'public',
    String? photo,
    LatLngPoint? photoAt,
  }) async {
    final id = const Uuid().v4(),
        start = DateTime.now().millisecondsSinceEpoch - daysAgo * 86400000 - 7200000,
        seconds = (km * 1000 / 3).round();
    await store.createRecording(
      id: id,
      userId: this.id,
      sport: Sport.run,
      title: 'Test run',
      visibility: visibility,
      startedMs: start,
    );
    for (var i = 0; i * 10 <= seconds; i++) {
      await store.addPoint(
        id,
        i,
        TrackPoint(
          segment: 0,
          timeMs: start + i * 10000,
          lat: -1.29,
          lng: 36.82 + i * 30 / (111195 * math.cos(1.29 * math.pi / 180)),
          accuracy: 5,
          altitude: 1600 + i * .5,
          speed: 3,
        ),
        i * 30,
        false,
      );
    }
    if (photo != null) {
      await store.queuePhoto(this.id, (id: const Uuid().v4(), activityId: id, file: photo, place: photoAt));
    }
    await store.finishRecording(
      id,
      endedMs: start + seconds * 1000,
      activeMs: seconds * 1000,
      title: 'Test run',
      description: 'Real API',
      visibility: visibility,
      sport: Sport.run,
    );
    final r = await sync.run(this.id);
    expect((r.uploaded, r.waiting, r.rejected.length), (1, 0, 0), reason: (await store.recording(id))?.lastError);
    return id;
  }
}

void main() {
  sqfliteFfiInit();
  group('against a real API', skip: api.isEmpty ? 'Set --dart-define=API=... to run' : false, () {
    late Phone ann, bob;
    setUpAll(() async {
      HttpOverrides.global = null;
      ann = await Phone.signUp('ann');
      bob = await Phone.signUp('bob');
    });

    test('sessions: wrong password, change, reset, sign out', () async {
      final p = await Phone.signUp('eve');
      final email = p.auth.email!;
      await expectLater(p.auth.changePassword('wrong', 'newpass123'), throwsA(isA<AuthException>()));
      await p.auth.changePassword('passw0rd1', 'newpass123');
      await p.auth.signOut();
      expect(
        await p.db.from('profiles').select('id').then<Object>((v) => v, onError: (Object e) => e),
        isA<PostgrestException>(),
      );
      await p.auth.sendReset(email);
      await p.auth.verifyReset(email, '123456');
      await p.auth.setPassword('another123');
      await p.auth.signOut();
      await p.auth.signIn(email, 'another123');
      expect(p.auth.email, email);
    });

    test('profile and settings', () async {
      final p = (await ann.social.profile(ann.id))!;
      expect((p.username, p.canView), (ann.name, true));
      expect(p.sports, [Sport.run, Sport.hike]);
      final s = await ann.db.from('user_settings').select(settingsColumns).eq('user_id', ann.id).single();
      expect((s['units'], s['hide_radius_m']), ('metric', 200));
      await ann.db
          .from('user_settings')
          .update({'units': 'imperial', 'timezone': 'Africa/Nairobi'})
          .eq('user_id', ann.id);
      expect(await bob.db.from('user_settings').select(settingsColumns).eq('user_id', ann.id), isEmpty);
      expect(await ann.db.rpc('username_available', params: {'p_username': bob.name}), false);
    });

    test('record, upload, read back, edit, conflict, delete', () async {
      final id = await ann.record(km: 5.2);
      final a = (await ann.activities.byId(id))!;
      expect(a.distanceM, closeTo(5200, 35));
      expect((a.splitsKm.length, a.ineligibleReason, a.description), (6, null, 'Real API'));
      expect(await ann.activities.exactRoute(id), isNotEmpty);
      expect(
        (await bob.activities.byId(id))!.polylines,
        isNot(await ann.store.cachedTrack(ann.id, id)),
        reason: 'others get the trimmed route',
      );
      expect(await bob.activities.exactRoute(id), isEmpty, reason: 'even when both use this phone');
      for (final table in ['activity_tracks', 'activity_gps_points', 'activity_best_efforts']) {
        expect(
          await bob.db.from(table).select().eq('activity_id', id),
          isEmpty,
          reason: '$table is for its owner only',
        );
      }
      expect(await bob.routes.gpsPoints(id), isEmpty);
      final points = await ann.routes.gpsPoints(id);
      expect(points, hasLength(174));
      expect(points.first.lat, closeTo(-1.29, 1e-6));
      expect(points.first.altitude, 1600);

      final news = await ann.db
          .from('notifications')
          .select(
            '*,actor:profiles!notifications_actor_id_fkey(display_name,avatar_path),activities(title),challenges(title),achievements(name)',
          )
          .eq('user_id', ann.id);
      expect(news.map((r) => AppNotification.fromJson(r).text), contains('Achievement unlocked: Off the line'));

      PendingEdit edit(String t, String? base) =>
          (activityId: id, delete: false, title: t, description: '', visibility: 'followers', base: base);
      await ann.store.queueEdit(ann.id, edit('Renamed', a.updatedAt));
      expect((await ann.sync.run(ann.id)).conflicts, isEmpty);
      expect((await ann.activities.byId(id))!.title, 'Renamed');
      await ann.store.queueEdit(ann.id, edit('Too late', a.updatedAt));
      expect((await ann.sync.run(ann.id)).conflicts, [id]);
      expect((await ann.activities.byId(id))!.title, 'Renamed');
      expect(await bob.activities.byId(id), isNull, reason: 'now followers only');

      await ann.store.queueEdit(ann.id, (
        activityId: id,
        delete: true,
        title: '',
        description: '',
        visibility: 'public',
        base: null,
      ));
      await ann.sync.run(ann.id);
      expect(await ann.activities.byId(id), isNull);
      expect((await ann.activities.refreshMine()).where((x) => x.id == id), isEmpty);
    });

    test('follow, feed paging, kudos, comments, notifications, block', () async {
      final ids = [for (var d = 1; d <= 3; d++) await ann.record(km: 1, daysAgo: d)];
      expect((await bob.social.search(ann.name, 0)).single.id, ann.id);
      expect(await bob.social.follow(ann.id), 'following');
      final feed = await bob.activities.feed([]);
      expect(feed.map((a) => a.id), containsAllInOrder(ids));
      expect((await bob.activities.feed(feed.sublist(0, 1))).first.id, feed[1].id);
      expect((await ann.social.connections(ann.id, 'followers', 0)).single.id, bob.id);

      await bob.activities.setKudos(ids.first, true);
      expect((await bob.activities.byId(ids.first))!.gaveKudos, isTrue);
      expect((await ann.activities.kudos(ids.first)).single['profiles']['username'], bob.name);
      await bob.activities.addComment(ids.first, ' Nice ');
      final c = (await ann.activities.comments(ids.first)).single;
      expect((c.body, c.name, c.edited), ('Nice', 'bob', false));
      await bob.activities.editComment(c.id, 'Nicer');
      expect((await ann.activities.comments(ids.first)).single.edited, isTrue);
      await ann.activities.deleteComment(c.id);
      expect(await bob.activities.comments(ids.first), isEmpty);
      await bob.activities.report('activity', ids.first, 'other', 'test');

      final rows = await ann.db
          .from('notifications')
          .select(
            '*,actor:profiles!notifications_actor_id_fkey(display_name,avatar_path),activities(title),challenges(title),achievements(name)',
          )
          .eq('user_id', ann.id);
      final texts = [for (final r in rows) AppNotification.fromJson(r).text];
      expect(texts, containsAll(['bob started following you', 'bob gave kudos to Test run']));
      expect(await ann.db.from('notifications').count(CountOption.exact).isFilter('read_at', null), rows.length);

      await ann.db
          .rpc('send_message', params: {'p_to': bob.id, 'p_body': 'x'})
          .then((_) {}, onError: (Object e) => fail('$e'));
      final chat = await bob.db
          .from('messages')
          .select()
          .or(
            'and(sender_id.eq.${bob.id},recipient_id.eq.${ann.id}),and(sender_id.eq.${ann.id},recipient_id.eq.${bob.id})',
          );
      expect(chat.single['body'], 'x');
      expect((await bob.db.rows('list_conversations')).single['unread'], 1);

      await bob.social.unfollow(ann.id);
      await ann.social.block(bob.id);
      expect(await bob.social.profile(ann.id), isNull);
      expect((await ann.social.blocked()).single.username, bob.name);
      await ann.social.unblock(bob.id);
    });

    test('private accounts and requests', () async {
      await bob.db.from('profiles').update({'is_private': true}).eq('id', bob.id);
      expect(await ann.social.follow(bob.id), 'requested');
      expect((await ann.social.profile(bob.id))!.requested, isTrue);
      expect((await bob.social.requests()).single.id, ann.id);
      await bob.social.respond(ann.id, true);
      expect((await ann.social.profile(bob.id))!.isFollowing, isTrue);
      await bob.db.from('profiles').update({'is_private': false}).eq('id', bob.id);
    });

    test('photos follow the activity', () async {
      final f = File('${Directory.systemTemp.createTempSync('paceon').path}/p.jpg')
        ..writeAsBytesSync([0xFF, 0xD8, 1, 2, 3, 0xFF, 0xD9]);
      final id = await ann.record(
        km: 1,
        daysAgo: 8,
        visibility: 'private',
        photo: f.path,
        photoAt: (lat: -1.29, lng: 36.824),
      );
      final a = (await ann.activities.byId(id))!;
      expect(a.photos, hasLength(1));
      expect(f.existsSync(), isFalse, reason: 'the local copy is removed after upload');
      final url = (await ann.activities.photoUrls(a.photos))[a.photos.single]!;
      final bytes = await (await (await HttpClient().getUrl(Uri.parse(url))).close()).expand((b) => b).toList();
      expect(bytes, [0xFF, 0xD8, 1, 2, 3, 0xFF, 0xD9]);
      expect(await bob.activities.photoUrls(a.photos), isEmpty);
      expect(await ann.activities.photoPlaces(id), {a.photos.single: (lat: -1.29, lng: 36.824)});
      expect(await bob.activities.photoPlaces(id), isEmpty);
      await ann.activities.deletePhoto(a.photos.single);
      expect((await ann.activities.byId(id))!.photos, isEmpty);
    });

    test('routes, discovery, communities and events', () async {
      final id = await ann.record(km: 2, daysAgo: 9);
      final shared = await ann.routes.create(name: 'River', sport: Sport.run, public: true, activityId: id);
      final drawn = await ann.routes.create(
        name: 'Drawn',
        sport: Sport.ride,
        public: false,
        points: [(lat: -1.2, lng: 36.8), (lat: -1.21, lng: 36.81)],
      );
      final near = await bob.routes.discover(near: (lat: -1.29, lng: 36.82), offset: 0);
      expect(near.map((r) => r.id), contains(shared));
      expect(await bob.routes.byId(drawn), isNull);
      expect(await bob.routes.discover(near: (lat: 50, lng: 0), offset: 0), isEmpty);
      await bob.routes.setSaved(shared, true);
      expect((await bob.routes.favourites()).single.name, 'River');
      expect((await ann.routes.mine()).map((r) => r.name), containsAll(['River', 'Drawn']));

      final name = 'Club ${ann.name}';
      final c = await ann.db
          .from('communities')
          .insert({'name': name, 'city': 'Nairobi', 'sport': 'run'})
          .select('id')
          .single();
      final found = await bob.db
          .from('community_cards')
          .select()
          .or('name.ilike."%$name%",city.ilike."%$name%"')
          .order('members', ascending: false)
          .order('id', ascending: true)
          .range(0, 19);
      expect((found.single['members'], found.single['joined']), (1, false));
      await bob.db.from('community_members').insert({'community_id': c['id']});
      expect(
        await bob.db
            .from('community_members')
            .select('profiles!community_members_user_id_fkey(id,username,display_name,avatar_path,is_private)')
            .eq('community_id', c['id']),
        hasLength(2),
      );
      await ann.db.from('events').insert({
        'community_id': c['id'],
        'title': 'Long run',
        'meeting_place': 'Gate A',
        'starts_at': DateTime.now().add(const Duration(days: 2)).toUtc().toIso8601String(),
      });
      final e = (await bob.db.from('event_cards').select().eq('community_id', c['id'])).single;
      await bob.db.from('event_attendees').insert({'event_id': e['id']});
      expect((await bob.db.from('event_cards').select().eq('id', e['id']).single())['attendees'], 1);
    });

    test('challenges, leaderboards, progress, goals, achievements', () async {
      await ann.record(km: 2);
      final list = [
        for (final r in await ann.db.rows('list_challenges', {'p_filter': 'active', 'p_sport': null, 'p_id': null}))
          Challenge.fromJson(r),
      ];
      final month = list.firstWhere((c) => c.title == 'Monthly 60K Run');
      await ann.db.from('challenge_participants').insert({'challenge_id': month.id});
      final ranks = [
        for (final r in await bob.db.rows('challenge_rankings', {
          'p_challenge': month.id,
          'p_limit': 50,
          'p_offset': 0,
        }))
          RankRow.fromJson(r),
      ];
      expect(ranks.firstWhere((r) => r.userId == ann.id).value, greaterThan(1900));
      final from = DateTime.now().subtract(const Duration(days: 30)).toUtc().toIso8601String(),
          to = DateTime.now().add(const Duration(days: 1)).toUtc().toIso8601String();
      for (final scope in ['global', 'friends']) {
        final b = await ann.db.rows('leaderboard', {
          'p_scope': scope,
          'p_metric': 'distance',
          'p_from': from,
          'p_to': to,
          'p_sport': 'run',
          'p_limit': 50,
          'p_offset': 0,
        });
        expect(b.map((r) => RankRow.fromJson(r).userId), contains(ann.id));
      }
      final sum = (await ann.db.rows('progress_summary', {'p_from': from, 'p_to': to, 'p_sport': null})).single;
      final series = await ann.db.rows('progress_series', {
        'p_from': from,
        'p_to': to,
        'p_bucket': 'week',
        'p_sport': null,
      });
      expect(series.fold<num>(0, (s, r) => s + r['distance_m']), closeTo(sum['distance_m'], 0.01));
      expect(await ann.db.rows('sport_distribution', {'p_from': from, 'p_to': to}), hasLength(1));
      expect(
        (await ann.db.rows('personal_records', {'p_sport': 'run'})).map((r) => r['record']),
        contains('fastest_1000'),
      );
      await ann.db.from('goals').insert({'metric': 'count', 'period': 'month', 'sport': null, 'target': 5.0});
      expect((await ann.db.rows('goal_progress')).single['value'], greaterThan(0));
      expect(await ann.db.from('user_achievements').select().eq('user_id', ann.id), isNotEmpty);
    });

    test('export, then delete the account with the right password only', () async {
      final p = await Phone.signUp('gone');
      final id = await p.record(km: 1);
      final e = await p.db.rpc('export_my_data');
      expect(e['activities'].single['id'], id);
      Future<void> delete(String pw) => p.db.functions.invoke('delete-account', body: {'password': pw});
      await expectLater(delete('wrong'), throwsA(isA<FunctionException>()));
      expect(await ann.activities.byId(id), isNotNull);
      await delete('passw0rd1');
      expect(await ann.activities.byId(id), isNull);
      expect(await ann.social.profile(p.id), isNull);
    });
  });
}
