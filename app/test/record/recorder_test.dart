import 'dart:async';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paceon/core/format.dart';
import 'package:paceon/core/sport.dart';
import 'package:paceon/features/record/engine/geo.dart';
import 'package:paceon/features/record/engine/route_follower.dart';
import 'package:paceon/features/record/engine/track.dart';
import 'package:paceon/features/record/engine/track_engine.dart';
import 'package:paceon/features/record/recorder.dart';
import 'package:paceon/features/record/voice.dart';
import 'package:paceon/features/sync/local_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class ScriptedGps implements LocationSource {
  StreamController<Fix>? out;
  final modes = <bool>[];
  @override
  Stream<Fix> watch(Sport sport, {required bool recording}) {
    modes.add(recording);
    return (out = StreamController<Fix>(sync: true)).stream;
  }
}

void main() {
  sqfliteFfiInit();
  const t0 = 1766500000000;
  var clock = t0, ids = 0;
  late LocalStore store;
  late ScriptedGps gps;
  Recorder make() => Recorder(store: store, source: gps, newId: () => 'rec${ids++}', now: () => clock);

  void move(int seconds) {
    for (var i = 0; i < seconds; i += 5) {
      clock += 5000;
      gps.out!.add(Fix(timeMs: clock, lat: 0, lng: (clock - t0) / 1000 * 3 / 111195, accuracy: 5, speed: 3));
    }
  }

  setUp(() async {
    clock = t0;
    ids = 0;
    gps = ScriptedGps();
    store = await LocalStore.open(databaseFactoryFfiNoIsolate, inMemoryDatabasePath);
  });
  tearDown(() => store.db.close());

  Future<void> begin(Recorder r) async {
    await r.prepare(Sport.run);
    await r.start(userId: 'u', title: 'Morning run', visibility: 'public');
  }

  test('start, pause, resume, save', () async {
    final r = make();
    await begin(r);
    expect(gps.modes, [false, true], reason: 'background delivery starts with the recording');
    move(60);
    await r.pause();
    move(60);
    await r.resume();
    move(60);
    final id = await r.save(title: 'Hills', description: 'Windy', visibility: 'private', sport: Sport.run);
    final saved = (await store.notUploaded('u')).single;
    expect((saved.id, saved.title, saved.visibility, saved.activeMs), (id, 'Hills', 'private', 120000));
    final points = await store.points(id);
    expect(points.map((p) => p.segment).toSet(), {0, 1});
    expect(TrackSummary.of(points).distance, closeTo(330, 2));
    expect(r.phase, RecordPhase.ready);
    expect(gps.out!.hasListener, isFalse, reason: 'GPS is off after saving');
  });

  test('a crash loses nothing that was accepted', () async {
    final a = make();
    await begin(a);
    move(120);
    await pumpEventQueue();
    // The process dies here: no pause, no save. A new one starts ten minutes later.
    clock += 600000;
    final b = make();
    expect(await b.recover('someone-else'), isFalse);
    expect(await b.recover('u'), isTrue);
    expect(b.phase, RecordPhase.paused);
    expect(b.engine.distance, a.engine.distance);
    expect(b.engine.activeMs(clock), 120000, reason: 'dead time is not active time');
    await b.resume();
    move(30);
    await b.save(title: 't', description: '', visibility: 'public', sport: Sport.run);
    expect((await store.notUploaded('u')).single.activeMs, 150000);
    expect(await store.unfinished('u'), isNull);
  });

  test('an automatic pause is saved, survives a crash and speaks', () async {
    final a = make(), said = <String>[];
    final coach = VoiceCoach(a, say: said.add, units: () => const Units());
    addTearDown(coach.dispose);
    await begin(a);
    var at = 0.0;
    Future<void> go(int seconds, double speed) async {
      for (var i = 0; i < seconds; i++) {
        clock += 1000;
        at += speed;
        gps.out!.add(Fix(timeMs: clock, lat: 0, lng: at / 111195, accuracy: 5, speed: speed));
        await pumpEventQueue(times: 1);
      }
    }

    await go(400, 3);
    await go(60, 0);
    expect(a.engine.autoPaused, isTrue);
    await pumpEventQueue();
    expect(said, ['1 kilometre. Time, 5 minutes 35 seconds. Last kilometre, 5 minutes 35 seconds.', 'Paused']);

    final b = make();
    expect(await b.recover('u'), isTrue);
    expect(b.engine.activeMs(clock), 401000, reason: 'the stop is not counted after a crash either');

    await go(400, 3);
    await pumpEventQueue();
    expect(said.skip(2), ['Resumed', startsWith('2 kilometres. Time, 11 minutes')]);
    coach.enabled = false;
    await go(400, 3);
    await pumpEventQueue();
    expect(said, hasLength(4));
    final live = a.engine.distance,
        id = await a.save(title: 't', description: '', visibility: 'public', sport: Sport.run);
    final points = await store.points(id);
    expect(TrackSummary.of(points).distance, closeTo(live, .01), reason: 'both points of a restart are stored');
    expect((await store.notUploaded('u')).single.activeMs, closeTo(1200000, 2000));
  });

  test('what the voice says', () {
    expect(spokenDuration(3661), '1 hour 1 minute 1 second');
    expect(spokenDuration(360), '6 minutes');
    expect(spokenDuration(0), '0 seconds');
    final ride = TrackEngine(Sport.ride)..start(t0), cues = VoiceCues();
    String? last;
    for (var s = 0; s <= 210; s++) {
      ride.onFix(Fix(timeMs: t0 + s * 1000, lat: 0, lng: s * 8 / 111195, accuracy: 5, speed: 8), t0 + s * 1000);
      last = cues.next(ride, t0 + s * 1000, const Units(imperial: true)) ?? last;
    }
    expect(last, matches(r'^1 mile\. Time, 3 minutes 2\d seconds\. Average speed, 1[78]\.\d miles per hour\.$'));
    // Joining halfway: the time of that kilometre is unknown, so it is not made up.
    final late = VoiceCues();
    expect(late.next(ride, t0 + 210000, const Units()), isNull);
  });

  test('a followed route survives a crash, speaks, and ends with the recording', () async {
    PlannedRoute line(String name) => PlannedRoute(
      id: name,
      name: name,
      polylines: [
        encodePolyline([(lat: 0, lng: 0), (lat: 0, lng: .02)]),
      ],
    );
    final a = make(), said = <String>[];
    final coach = VoiceCoach(a, say: said.add, units: () => const Units());
    addTearDown(coach.dispose);
    await a.prepare(Sport.run);
    a.follow(line('River'));
    await a.start(userId: 'u', title: 'Run', visibility: 'public');
    for (var i = 0; i < 24; i++) {
      move(5);
      await pumpEventQueue(times: 1);
    }
    await pumpEventQueue();
    expect(said, ['You are on the route']);
    final left = a.following!.left;
    expect(left, closeTo(2224 - 360, 3));

    final b = make();
    expect(await b.recover('u'), isTrue);
    expect((b.following!.route.name, b.following!.status), ('River', RouteStatus.on));
    expect(b.following!.left, closeTo(left, 1), reason: 'the progress is worked out again');

    a.follow(line('Hill'));
    await pumpEventQueue();
    final c = make();
    await c.recover('u');
    expect(c.following!.route.name, 'Hill', reason: 'it can change during a recording');
    await a.save(title: 't', description: '', visibility: 'public', sport: Sport.run);
    expect(a.following, isNull);

    await begin(a);
    await pumpEventQueue();
    final d = make();
    await d.recover('u');
    expect(d.following, isNull, reason: 'the next recording does not inherit it');
    await a.discard();
    a.follow(line('River'));
    await a.release();
    expect(a.following, isNull, reason: 'closing the record screen forgets it');
  });

  test('discard removes the recording and its points', () async {
    final r = make();
    await begin(r);
    move(20);
    await r.discard();
    expect(await store.db.query('points'), isEmpty);
    expect(await store.unfinished('u'), isNull);
  });

  test('photos keep their place through a crash and wait for the save', () async {
    final dir = Directory.systemTemp.createTempSync('paceon');
    addTearDown(() => dir.deleteSync(recursive: true));
    File shot(String n) => File('${dir.path}/$n.jpg')..writeAsBytesSync([1]);
    final a = make();
    await begin(a);
    expect(a.place, isNull, reason: 'no reading yet');
    move(60);
    final here = a.place!;
    await a.addPhoto(shot('view').path, at: here);
    await a.addPhoto(shot('gallery').path);
    expect(await store.pendingCount('u'), 0, reason: 'nothing waits to upload while recording');
    expect(await store.duePhotos('u', clock), isEmpty);

    final b = make();
    expect(await b.recover('u'), isTrue);
    expect([for (final p in b.photos) p.place], [here, null]);
    await b.removePhoto(b.photos.last);
    expect(File('${dir.path}/gallery.jpg').existsSync(), isFalse);
    final id = await b.save(title: 't', description: '', visibility: 'public', sport: Sport.run);
    expect(b.photos, isEmpty);
    expect((await store.photosOf(id)).single.place, here);
    expect(await store.pendingCount('u'), 2, reason: 'the activity and its photo');
  });

  test('discarding deletes the photos, and a place must be fresh and precise', () async {
    final dir = Directory.systemTemp.createTempSync('paceon');
    addTearDown(() => dir.deleteSync(recursive: true));
    final file = File('${dir.path}/a.jpg')..writeAsBytesSync([1]);
    final r = make();
    await begin(r);
    move(10);
    clock += 61000;
    expect(r.place, isNull, reason: 'too old');
    gps.out!.add(Fix(timeMs: clock, lat: 0, lng: 0, accuracy: 80));
    expect(r.place, isNull, reason: 'too coarse');
    await r.addPhoto(file.path);
    for (var i = 1; i < Recorder.maxPhotos; i++) {
      await r.addPhoto('${dir.path}/none$i.jpg');
    }
    await expectLater(r.addPhoto('${dir.path}/ninth.jpg'), throwsStateError);
    await r.discard();
    expect(file.existsSync(), isFalse);
    expect(await store.db.query('photos'), isEmpty);
  });

  test('a phone with the first database version keeps its data', () async {
    final dir = Directory.systemTemp.createTempSync('paceon'), path = '${dir.path}/old.db';
    addTearDown(() => dir.deleteSync(recursive: true));
    final old = await databaseFactoryFfiNoIsolate.openDatabase(
      path,
      options: OpenDatabaseOptions(
        version: 1,
        onCreate: (db, _) => db.execute(
          'create table photos (id text primary key, user_id text not null, activity_id text not null, '
          'file text not null, attempts integer not null default 0, next_attempt_ms integer not null default 0)',
        ),
      ),
    );
    await old.insert('photos', {'id': 'p', 'user_id': 'u', 'activity_id': 'a', 'file': 'x.jpg'});
    await old.close();
    final upgraded = await LocalStore.open(databaseFactoryFfiNoIsolate, path);
    addTearDown(upgraded.db.close);
    await upgraded.queuePhoto('u', (id: 'q', activityId: 'a', file: 'y.jpg', place: (lat: 1.5, lng: 2)));
    expect([for (final p in await upgraded.photosOf('a')) p.place], [null, (lat: 1.5, lng: 2.0)]);
  });

  test('losing the location service is reported and the clock keeps going', () async {
    final r = make();
    await begin(r);
    move(10);
    gps.out!.addError(Exception('GPS off'));
    expect(r.locationError, isNotNull);
    clock += 20000;
    expect(r.engine.activeMs(clock), 30000);
    await r.discard();
  });

  test('leaving the screen stops GPS only when idle', () async {
    final r = make();
    await r.prepare(Sport.run);
    await r.release();
    expect(gps.out!.hasListener, isFalse);
    await begin(r);
    await r.release();
    expect(gps.out!.hasListener, isTrue);
    await r.discard();
  });
}
