import 'dart:convert';

import 'package:sqflite/sqflite.dart';

import '../../core/sport.dart';
import '../record/engine/geo.dart';
import '../record/engine/track.dart';

/// Upload state of a finished recording.
enum UploadState { waiting, rejected }

class LocalRecording {
  LocalRecording(this._r);
  final Map<String, Object?> _r;

  String get id => _r['id'] as String;
  String get userId => _r['user_id'] as String;
  Sport get sport => Sport.parse(_r['sport']);
  String get title => _r['title'] as String;
  String get description => _r['description'] as String;
  String get visibility => _r['visibility'] as String;
  bool get finished => _r['status'] == 'finished';
  int get startedMs => _r['started_ms'] as int;
  int? get endedMs => _r['ended_ms'] as int?;
  int get activeMs => _r['active_ms'] as int;
  int? get resumedMs => _r['resumed_ms'] as int?;
  int get segment => _r['segment'] as int;
  bool get mocked => _r['mocked'] == 1;
  double get distance => (_r['distance_m'] as num).toDouble();
  UploadState get upload => _r['upload'] == 'rejected' ? UploadState.rejected : UploadState.waiting;
  int get attempts => _r['attempts'] as int;
  String? get lastError => _r['last_error'] as String?;
}

typedef PendingEdit = ({
  String activityId,
  bool delete,
  String title,
  String description,
  String visibility,
  String? base,
});

/// [place] is where it was taken. Null for photos chosen from the gallery.
typedef PendingPhoto = ({String id, String activityId, String file, LatLngPoint? place});

/// Everything that must survive without a network: recordings with their GPS points, queued
/// edits and photos, and a copy of the athlete's own activities for offline reading.
///
/// Rows belong to a user id, so two people sharing a phone never see each other's data.
class LocalStore {
  LocalStore(this.db);
  final Database db;

  static Future<LocalStore> open(DatabaseFactory factory, String path) async => LocalStore(
    await factory.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 2,
        onConfigure: (db) async {
          await db.execute('pragma foreign_keys = on');
          // Every committed point is on disk even if the battery dies a moment later.
          await db.rawQuery('pragma journal_mode = wal');
          await db.execute('pragma synchronous = full');
        },
        onUpgrade: (db, _, _) async {
          // Version 2 remembers where a photo was taken.
          await db.execute('alter table photos add column lat real');
          await db.execute('alter table photos add column lng real');
        },
        onCreate: (db, _) async {
          final b = db.batch()
            ..execute('''create table recordings (id text primary key, user_id text not null, sport text not null,
              title text not null, description text not null default '', visibility text not null, status text not null,
              started_ms integer not null, ended_ms integer, active_ms integer not null default 0, resumed_ms integer,
              segment integer not null default 0, mocked integer not null default 0, distance_m real not null default 0,
              upload text not null default 'waiting', attempts integer not null default 0,
              next_attempt_ms integer not null default 0, last_error text)''')
            ..execute('''create table points (recording_id text not null references recordings (id) on delete cascade,
              seq integer not null, segment integer not null, t integer not null, lat real not null, lng real not null,
              alt real, acc real not null, spd real, primary key (recording_id, seq)) without rowid''')
            ..execute(
              '''create table edits (activity_id text primary key, user_id text not null, is_delete integer not null,
              title text not null, description text not null, visibility text not null, base text,
              attempts integer not null default 0, next_attempt_ms integer not null default 0)''',
            )
            ..execute('''create table photos (id text primary key, user_id text not null, activity_id text not null,
              file text not null, attempts integer not null default 0, next_attempt_ms integer not null default 0,
              lat real, lng real)''')
            ..execute('''create table cache (id text primary key, user_id text not null, started_at text not null,
              card text not null, track text)''')
            ..execute('create index cache_user on cache (user_id, started_at desc)')
            ..execute('create table kv (key text primary key, value text not null)');
          await b.commit(noResult: true);
        },
      ),
    ),
  );

  // Recording ---------------------------------------------------------------

  Future<void> createRecording({
    required String id,
    required String userId,
    required Sport sport,
    required String title,
    required String visibility,
    required int startedMs,
  }) => db.insert('recordings', {
    'id': id, 'user_id': userId, 'sport': sport.name, 'title': title, 'visibility': visibility,
    'status': 'recording', 'started_ms': startedMs, 'resumed_ms': startedMs, //
  });

  Future<void> addPoint(String id, int seq, TrackPoint p, double distance, bool mocked) => db.transaction((tx) async {
    await tx.insert('points', {
      'recording_id': id, 'seq': seq, 'segment': p.segment, 't': p.timeMs, 'lat': p.lat, 'lng': p.lng,
      'alt': p.altitude, 'acc': p.accuracy, 'spd': p.speed, //
    });
    await tx.update(
      'recordings',
      {'distance_m': distance, 'segment': p.segment, 'mocked': mocked ? 1 : 0},
      where: 'id = ?',
      whereArgs: [id],
    );
  });

  Future<void> setClock(String id, {required int activeMs, required int? resumedMs}) => db.update(
    'recordings',
    {'active_ms': activeMs, 'resumed_ms': resumedMs, 'status': resumedMs == null ? 'paused' : 'recording'},
    where: 'id = ?',
    whereArgs: [id],
  );

  Future<void> finishRecording(
    String id, {
    required int endedMs,
    required int activeMs,
    required String title,
    required String description,
    required String visibility,
    required Sport sport,
  }) => db.update(
    'recordings',
    {
      'status': 'finished', 'ended_ms': endedMs, 'active_ms': activeMs, 'resumed_ms': null, 'title': title,
      'description': description, 'visibility': visibility, 'sport': sport.name, //
    },
    where: 'id = ?',
    whereArgs: [id],
  );

  Future<void> deleteRecording(String id) => db.transaction((tx) async {
    await tx.delete('recordings', where: 'id = ?', whereArgs: [id]);
    await tx.delete('photos', where: 'activity_id = ?', whereArgs: [id]);
  });

  /// A recording that was interrupted by a crash, a reboot or a flat battery.
  Future<LocalRecording?> unfinished(String userId) async {
    final r = await db.query(
      'recordings',
      where: "user_id = ? and status <> 'finished'",
      whereArgs: [userId],
      orderBy: 'started_ms desc',
      limit: 1,
    );
    return r.isEmpty ? null : LocalRecording(r.first);
  }

  Future<LocalRecording?> recording(String id) async {
    final r = await db.query('recordings', where: 'id = ?', whereArgs: [id]);
    return r.isEmpty ? null : LocalRecording(r.first);
  }

  Future<List<TrackPoint>> points(String id) async => [
    for (final r in await db.query('points', where: 'recording_id = ?', whereArgs: [id], orderBy: 'seq'))
      TrackPoint.fromWire([r['segment'], r['t'], r['lat'], r['lng'], r['alt'], r['acc'], r['spd']]),
  ];

  /// Finished recordings that are not on the server yet, newest first.
  Future<List<LocalRecording>> notUploaded(String userId) async => [
    for (final r in await db.query(
      'recordings',
      where: "user_id = ? and status = 'finished'",
      whereArgs: [userId],
      orderBy: 'started_ms desc',
    ))
      LocalRecording(r),
  ];

  // Queue -------------------------------------------------------------------

  Future<List<LocalRecording>> dueRecordings(String userId, int now) async => [
    for (final r in await db.query(
      'recordings',
      where: "user_id = ? and status = 'finished' and upload = 'waiting' and next_attempt_ms <= ?",
      whereArgs: [userId, now],
      orderBy: 'started_ms',
    ))
      LocalRecording(r),
  ];

  Future<void> retryLater(String table, String key, String id, int nextMs, [String? error]) => db.rawUpdate(
    'update $table set attempts = attempts + 1, next_attempt_ms = ?${table == 'recordings' ? ', last_error = ?' : ''} where $key = ?',
    [nextMs, if (table == 'recordings') error, id],
  );

  Future<void> reject(String id, String error) =>
      db.update('recordings', {'upload': 'rejected', 'last_error': error}, where: 'id = ?', whereArgs: [id]);

  /// Makes everything due now, including uploads the server turned down.
  Future<void> retryNow(String userId) async {
    final b = db.batch();
    for (final t in ['recordings', 'edits', 'photos']) {
      b.rawUpdate(
        "update $t set next_attempt_ms = 0${t == 'recordings' ? ", upload = 'waiting'" : ''} where user_id = ?",
        [userId],
      );
    }
    await b.commit(noResult: true);
  }

  // Android 10 and older ship an SQLite without upserts, hence update-then-insert.
  Future<void> _upsert(String table, String key, Map<String, Object?> onUpdate, Map<String, Object?> onInsert) =>
      db.transaction((tx) async {
        final n = await tx.update(table, onUpdate, where: '$key = ?', whereArgs: [onInsert[key]]);
        if (n == 0) await tx.insert(table, onInsert);
      });

  /// A later edit replaces an earlier queued one but keeps the version it started from.
  Future<void> queueEdit(String userId, PendingEdit e) {
    final change = {
      'is_delete': e.delete ? 1 : 0, 'title': e.title, 'description': e.description, 'visibility': e.visibility,
      'attempts': 0, 'next_attempt_ms': 0, //
    };
    return _upsert('edits', 'activity_id', change, {
      ...change, 'activity_id': e.activityId, 'user_id': userId, 'base': e.base, //
    });
  }

  Future<List<({PendingEdit edit, int attempts})>> dueEdits(String userId, int now) async => [
    for (final r in await db.query('edits', where: 'user_id = ? and next_attempt_ms <= ?', whereArgs: [userId, now]))
      (
        edit: (
          activityId: r['activity_id'] as String,
          delete: r['is_delete'] == 1,
          title: r['title'] as String,
          description: r['description'] as String,
          visibility: r['visibility'] as String,
          base: r['base'] as String?,
        ),
        attempts: r['attempts'] as int,
      ),
  ];

  Future<void> clearEdit(String id) => db.delete('edits', where: 'activity_id = ?', whereArgs: [id]);

  Future<void> queuePhoto(String userId, PendingPhoto p) => db.insert('photos', {
    'id': p.id, 'user_id': userId, 'activity_id': p.activityId, 'file': p.file,
    'lat': p.place?.lat, 'lng': p.place?.lng, //
  });

  static PendingPhoto _photo(Map<String, Object?> r) => (
    id: r['id'] as String,
    activityId: r['activity_id'] as String,
    file: r['file'] as String,
    place: r['lat'] == null ? null : (lat: r['lat'] as double, lng: r['lng'] as double),
  );

  /// Photos of an activity that are still on this phone, in the order they were added.
  Future<List<PendingPhoto>> photosOf(String activityId) async => [
    for (final r in await db.query('photos', where: 'activity_id = ?', whereArgs: [activityId], orderBy: 'rowid'))
      _photo(r),
  ];

  /// Photos wait until their activity exists on the server.
  Future<List<({PendingPhoto photo, int attempts})>> duePhotos(String userId, int now) async => [
    for (final r in await db.rawQuery(
      'select * from photos where user_id = ? and next_attempt_ms <= ? and activity_id not in (select id from recordings)',
      [userId, now],
    ))
      (photo: _photo(r), attempts: r['attempts'] as int),
  ];

  Future<void> clearPhoto(String id) => db.delete('photos', where: 'id = ?', whereArgs: [id]);

  /// Photos of a recording still under way are not waiting for anything yet.
  Future<int> pendingCount(String userId) async => Sqflite.firstIntValue(
    await db.rawQuery(
      '''select (select count(*) from recordings where user_id = ?1 and status = 'finished')
        + (select count(*) from edits where user_id = ?1) + (select count(*) from photos where user_id = ?1
          and activity_id not in (select id from recordings where status <> 'finished'))''',
      [userId],
    ),
  )!;

  // Offline copy of the athlete's own activities -----------------------------

  Future<void> cache(String userId, Map<String, dynamic> card, {List<String>? track}) {
    final row = {
      'id': card['id'], 'user_id': userId, 'started_at': card['started_at'], 'card': jsonEncode(card),
      if (track != null) 'track': jsonEncode(track), //
    };
    return _upsert('cache', 'id', row, row);
  }

  /// Cached activities with queued edits applied and queued deletions hidden.
  Future<List<Map<String, dynamic>>> cachedCards(String userId, {String? id}) async => [
    for (final r in await db.rawQuery(
      '''select c.card, e.title, e.description, e.visibility from cache c left join edits e on e.activity_id = c.id
        where c.user_id = ?1 and coalesce(e.is_delete, 0) = 0 and (?2 is null or c.id = ?2) order by c.started_at desc''',
      [userId, id],
    ))
      {
        ...jsonDecode(r['card'] as String) as Map<String, dynamic>,
        if (r['title'] != null) ...{
          'title': r['title'],
          'description': r['description'],
          'visibility': r['visibility'],
        },
      },
  ];

  /// Scoped to the account: two people may share a phone.
  Future<List<String>?> cachedTrack(String userId, String id) async {
    final r = await db.query('cache', columns: ['track'], where: 'id = ? and user_id = ?', whereArgs: [id, userId]);
    final t = r.firstOrNull?['track'] as String?;
    return t == null ? null : List<String>.from(jsonDecode(t));
  }

  /// Keeps the exact route of an activity that is already cached.
  Future<void> cacheTrack(String userId, String id, List<String> track) =>
      db.update('cache', {'track': jsonEncode(track)}, where: 'id = ? and user_id = ?', whereArgs: [id, userId]);

  Future<void> uncache(String id) => db.delete('cache', where: 'id = ?', whereArgs: [id]);

  /// Drops cached copies the server no longer has. Queued work is untouched.
  Future<void> keepOnly(String userId, Set<String> ids) async {
    for (final r in await db.query('cache', columns: ['id'], where: 'user_id = ?', whereArgs: [userId])) {
      if (!ids.contains(r['id'])) await uncache(r['id'] as String);
    }
  }

  Future<void> put(String key, Object? value) =>
      db.insert('kv', {'key': key, 'value': jsonEncode(value)}, conflictAlgorithm: ConflictAlgorithm.replace);

  Future<dynamic> get(String key) async {
    final r = await db.query('kv', where: 'key = ?', whereArgs: [key]);
    return r.isEmpty ? null : jsonDecode(r.first['value'] as String);
  }

  /// After account deletion nothing of that person may remain on the phone.
  Future<void> wipe(String userId) async {
    final b = db.batch();
    for (final t in ['recordings', 'edits', 'photos', 'cache']) {
      b.delete(t, where: 'user_id = ?', whereArgs: [userId]);
    }
    b.delete('kv', where: 'key like ?', whereArgs: ['$userId/%']);
    await b.commit(noResult: true);
  }
}
