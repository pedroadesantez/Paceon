import 'dart:async';

import 'package:flutter_test/flutter_test.dart';
import 'package:paceon/core/sport.dart';
import 'package:paceon/features/record/engine/track.dart';
import 'package:paceon/features/record/engine/track_engine.dart';
import 'package:paceon/features/record/recorder.dart';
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

  test('discard removes the recording and its points', () async {
    final r = make();
    await begin(r);
    move(20);
    await r.discard();
    expect(await store.db.query('points'), isEmpty);
    expect(await store.unfinished('u'), isNull);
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
