import 'package:flutter_test/flutter_test.dart';
import 'package:paceon/core/sport.dart';
import 'package:paceon/features/record/engine/track.dart';
import 'package:paceon/features/sync/local_store.dart';
import 'package:paceon/features/sync/sync_engine.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class FakeServer implements SyncGateway {
  final saved = <String, Map<String, dynamic>>{};
  final log = <String>[];
  bool online = true, dropReply = false, conflict = false;
  String? refuse;

  void _net(String what) {
    log.add(what);
    if (!online) throw Exception('offline');
  }

  @override
  Future<String> upload(Map<String, Object?> p) async {
    _net('upload');
    if (refuse != null) throw PermanentSyncError(refuse!);
    final id = p['id'] as String, status = saved.containsKey(id) ? 'exists' : 'created';
    saved[id] = {
      'id': id,
      'title': p['title'],
      'description': '',
      'visibility': p['visibility'],
      'started_at': '2026-01-0${saved.length + 1}',
      'points': (p['points'] as List).length,
    };
    if (dropReply) throw Exception('connection lost after the server saved it');
    return status;
  }

  @override
  Future<String> edit(PendingEdit e) async {
    _net('edit');
    if (!saved.containsKey(e.activityId)) return 'missing';
    if (conflict) return 'conflict';
    saved[e.activityId]!['title'] = e.title;
    return 'updated';
  }

  @override
  Future<void> delete(String id) async {
    _net('delete');
    saved.remove(id);
  }

  @override
  Future<void> uploadPhoto(PendingPhoto p) async => _net('photo');

  @override
  Future<({Map<String, dynamic> card, List<String> track})?> fetch(String id) async {
    _net('fetch');
    return saved[id] == null ? null : (card: Map.of(saved[id]!), track: ['abc']);
  }
}

void main() {
  sqfliteFfiInit();
  late LocalStore store;
  late FakeServer server;
  late SyncEngine sync;
  var clock = 0;

  Future<void> record(String id, {String user = 'u1'}) async {
    await store.createRecording(
      id: id,
      userId: user,
      sport: Sport.run,
      title: 'Run $id',
      visibility: 'public',
      startedMs: 1000,
    );
    for (var i = 0; i < 3; i++) {
      await store.addPoint(
        id,
        i,
        TrackPoint(segment: 0, timeMs: 1000 + i * 1000, lat: 1, lng: 1 + i / 1e4, accuracy: 5),
        i * 11.0,
        false,
      );
    }
    await store.finishRecording(
      id,
      endedMs: 9000,
      activeMs: 8000,
      title: 'Run $id',
      description: '',
      visibility: 'public',
      sport: Sport.run,
    );
  }

  setUp(() async {
    clock = 1000000;
    store = await LocalStore.open(databaseFactoryFfiNoIsolate, inMemoryDatabasePath);
    server = FakeServer();
    sync = SyncEngine(store, server, now: () => clock);
  });
  tearDown(() => store.db.close());

  test('an offline recording is kept, retried with backoff, then uploaded once', () async {
    await record('a');
    server.online = false;
    expect((await sync.run('u1')).waiting, 1);
    expect(await store.points('a'), hasLength(3));
    await sync.run('u1');
    expect(server.log, ['upload'], reason: 'not due yet');
    server.online = true;
    clock += 31000;
    expect((await sync.run('u1')).uploaded, 1);
    expect(server.saved['a']!['points'], 3);
    expect(await store.notUploaded('u1'), isEmpty);
    expect((await store.cachedCards('u1')).single['title'], 'Run a');
    expect(await store.cachedTrack('u1', 'a'), ['abc']);
    expect(await store.cachedTrack('u2', 'a'), isNull, reason: 'another account on this phone');
  });

  test('a reply lost after saving does not create a duplicate', () async {
    await record('a');
    server.dropReply = true;
    await sync.run('u1');
    expect(await store.notUploaded('u1'), hasLength(1));
    server.dropReply = false;
    clock += 31000;
    await sync.run('u1');
    expect(server.saved, hasLength(1));
    expect(await store.notUploaded('u1'), isEmpty);
  });

  test('a refused recording is kept with its reason and can be retried', () async {
    await record('a');
    server.refuse = 'Activity times are not valid';
    expect((await sync.run('u1')).rejected, ['a']);
    final r = (await store.notUploaded('u1')).single;
    expect((r.upload, r.lastError), (UploadState.rejected, 'Activity times are not valid'));
    expect(await store.points('a'), hasLength(3));
    server.refuse = null;
    await store.retryNow('u1');
    expect((await sync.run('u1')).uploaded, 1);
  });

  test('simultaneous triggers share one run', () async {
    await record('a');
    await Future.wait([sync.run('u1'), sync.run('u1'), sync.run('u1')]);
    expect(server.log.where((l) => l == 'upload'), hasLength(1));
  });

  test('one failure does not hold back the others', () async {
    await record('a');
    await record('b');
    server.refuse = 'no';
    await sync.run('u1');
    expect(server.log, ['upload', 'upload']);
  });

  test('edits made offline show at once, merge, and sync later', () async {
    await record('a');
    await sync.run('u1');
    server.online = false;
    PendingEdit e(String t) =>
        (activityId: 'a', delete: false, title: t, description: 'd', visibility: 'private', base: 'v1');
    await store.queueEdit('u1', e('First'));
    await store.queueEdit('u1', e('Second'));
    expect((await store.cachedCards('u1')).single['title'], 'Second');
    await sync.run('u1');
    server.online = true;
    clock += 31000;
    await sync.run('u1');
    expect(server.saved['a']!['title'], 'Second');
    expect(await store.pendingCount('u1'), 0);
  });

  test('a conflicting edit is reported and the server version wins', () async {
    await record('a');
    await sync.run('u1');
    server
      ..conflict = true
      ..saved['a']!['title'] = 'From my tablet';
    await store.queueEdit('u1', (
      activityId: 'a',
      delete: false,
      title: 'Phone',
      description: '',
      visibility: 'public',
      base: 'old',
    ));
    expect((await sync.run('u1')).conflicts, ['a']);
    expect((await store.cachedCards('u1')).single['title'], 'From my tablet');
  });

  test('an offline deletion hides the activity and reaches the server later', () async {
    await record('a');
    await sync.run('u1');
    await store.queueEdit('u1', (
      activityId: 'a',
      delete: true,
      title: '',
      description: '',
      visibility: 'public',
      base: null,
    ));
    expect(await store.cachedCards('u1'), isEmpty);
    await sync.run('u1');
    expect(server.saved, isEmpty);
  });

  test('photos wait for their activity', () async {
    await record('a');
    await store.queuePhoto('u1', (id: 'p', activityId: 'a', file: 'x.jpg', place: null));
    server.online = false;
    await sync.run('u1');
    expect(server.log, ['upload']);
    server.online = true;
    clock += 31000;
    await sync.run('u1');
    expect(server.log.last, 'photo');
    expect(await store.pendingCount('u1'), 0);
  });

  test('accounts on one phone are separate', () async {
    await record('a');
    await record('b', user: 'u2');
    await sync.run('u1');
    expect(server.saved.keys, ['a']);
    expect(await store.cachedCards('u2'), isEmpty);
    await store.wipe('u2');
    expect(await store.notUploaded('u2'), isEmpty);
    expect(await store.cachedCards('u1'), hasLength(1));
  });
}
