import 'dart:async';
import 'dart:io';

import '../../core/sport.dart';
import '../sync/local_store.dart';
import 'engine/geo.dart';
import 'engine/track.dart';
import 'engine/track_engine.dart';

/// Where readings come from. The app uses the phone's GPS; tests use a script.
abstract interface class LocationSource {
  /// [recording] asks for delivery that continues with the screen off.
  Stream<Fix> watch(Sport sport, {required bool recording});
}

/// Joins the engine to storage. Every accepted point and every state change is written
/// before the next one is handled, so a crash loses at most the reading in flight.
class Recorder {
  Recorder({required this.store, required this.source, required this.newId, int Function()? now})
    : now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  final LocalStore store;
  final LocationSource source;
  final String Function() newId;
  final int Function() now;

  TrackEngine engine = TrackEngine(Sport.run);
  String? id;
  Fix? lastFix;
  String? _userId;

  /// The server accepts this many for one activity.
  static const maxPhotos = 8;

  /// Photos of the current recording. Each is stored at once, so a crash does not lose it.
  List<PendingPhoto> photos = const [];

  /// Problems from the location stream or from storage. Null when all is well.
  Object? locationError, storageError;

  final _changes = StreamController<void>.broadcast();
  Stream<void> get changes => _changes.stream;
  // ignore: cancel_subscriptions, cancelled in _stopListening
  StreamSubscription<Fix>? _sub;
  Future<void> _writes = Future.value();
  Timer? _retry;
  bool _autoPause = true;

  /// How many points of the current recording have been handed to storage.
  int _stored = 0;
  bool _wantLocation = false;

  RecordPhase get phase => engine.phase;
  bool get active => phase == RecordPhase.recording || phase == RecordPhase.paused;

  bool get autoPause => _autoPause;
  set autoPause(bool on) {
    _autoPause = on;
    final wasPaused = engine.autoPaused;
    engine.setAutoPause(on, now());
    if (wasPaused != engine.autoPaused) unawaited(_saveClock());
    _changes.add(null);
  }

  TrackEngine _fresh(Sport sport) => TrackEngine(sport)..setAutoPause(_autoPause, now());

  /// Warms up the GPS before Start so the first point is a good one.
  Future<void> prepare(Sport sport) async {
    if (active) return;
    engine = _fresh(sport);
    id = null;
    await _listen(recording: false);
  }

  Future<void> start({required String userId, required String title, required String visibility}) async {
    final t = now(), newRecording = newId();
    await store.createRecording(
      id: newRecording,
      userId: userId,
      sport: engine.sport,
      title: title,
      visibility: visibility,
      startedMs: t,
    );
    id = newRecording;
    _userId = userId;
    photos = const [];
    storageError = null;
    _stored = 0;
    engine.start(t);
    _changes.add(null);
    await _listen(recording: true);
  }

  Future<void> pause() async {
    engine.pause(now());
    _changes.add(null);
    await _saveClock();
  }

  Future<void> resume() async {
    engine.resume(now());
    _changes.add(null);
    await _saveClock();
    if (_sub == null) await _listen(recording: true);
  }

  /// Where the athlete is now, or null when the last reading is too old or too coarse for a pin.
  LatLngPoint? get place {
    final f = lastFix;
    return f == null || f.accuracy > 50 || now() - f.timeMs > 60000 ? null : (lat: f.lat, lng: f.lng);
  }

  /// Adds a photo saved at [file]. The file belongs to the recorder from here on.
  Future<void> addPhoto(String file, {LatLngPoint? at}) async {
    if (photos.length >= maxPhotos) throw StateError('Too many photos');
    final PendingPhoto photo = (id: newId(), activityId: id!, file: file, place: at);
    await store.queuePhoto(_userId!, photo);
    photos = [...photos, photo];
    _changes.add(null);
  }

  Future<void> removePhoto(PendingPhoto photo) async {
    await store.clearPhoto(photo.id);
    photos = [
      for (final p in photos)
        if (p.id != photo.id) p,
    ];
    _deleteFile(photo);
    _changes.add(null);
  }

  void _deleteFile(PendingPhoto p) {
    final f = File(p.file);
    if (f.existsSync()) f.deleteSync();
  }

  /// Stops the clock. The recording is kept until it is saved or discarded.
  Future<void> stop() => pause();

  Future<String> save({
    required String title,
    required String description,
    required String visibility,
    required Sport sport,
  }) async {
    final saved = id!;
    engine.finish(now());
    await _stopListening();
    await _writes;
    await store.finishRecording(
      saved,
      endedMs: engine.endedMs!,
      activeMs: engine.activeMsStored,
      title: title,
      description: description,
      visibility: visibility,
      sport: sport,
    );
    _reset();
    return saved;
  }

  Future<void> discard() async {
    final gone = id;
    await _stopListening();
    await _writes;
    if (gone != null) await store.deleteRecording(gone);
    photos.forEach(_deleteFile);
    _reset();
  }

  /// Picks up an interrupted recording, paused, with time counted up to its last point.
  Future<bool> recover(String userId) async {
    if (active) return false;
    final r = await store.unfinished(userId);
    if (r == null) return false;
    final points = await store.points(r.id);
    final resumed = r.resumedMs;
    final lastMs = points.isEmpty ? r.startedMs : points.last.timeMs;
    engine = TrackEngine.restore(
      sport: r.sport,
      startedMs: r.startedMs,
      activeMs: r.activeMs + (resumed == null || lastMs < resumed ? 0 : lastMs - resumed),
      segment: r.segment,
      points: points,
      mocked: r.mocked,
    )..setAutoPause(_autoPause, now());
    _stored = points.length;
    id = r.id;
    _userId = userId;
    photos = await store.photosOf(r.id);
    await _saveClock();
    _changes.add(null);
    return true;
  }

  /// Stops GPS when the record screen closes, unless an activity is under way.
  Future<void> release() async {
    if (!active) await _stopListening();
  }

  Future<void> dispose() async {
    await _stopListening();
    await _changes.close();
  }

  void _reset() {
    engine = _fresh(engine.sport);
    id = null;
    photos = const [];
    _changes.add(null);
  }

  Future<void> _saveClock() {
    final current = id;
    if (current == null) return Future.value();
    final activeMs = engine.activeMsStored, resumedMs = engine.resumedMs;
    return _write(() => store.setClock(current, activeMs: activeMs, resumedMs: resumedMs));
  }

  Future<void> _listen({required bool recording}) async {
    await _stopListening();
    _wantLocation = true;
    locationError = null;
    _sub = source
        .watch(engine.sport, recording: recording)
        .listen(
          _onFix,
          onError: (Object e) {
            locationError = e;
            _changes.add(null);
            _retryLater(recording);
          },
          onDone: () => _retryLater(recording),
        );
  }

  /// GPS may be switched off mid-activity. The clock keeps running; keep trying to reconnect.
  void _retryLater(bool recording) {
    if (!_wantLocation) return;
    _retry?.cancel();
    _retry = Timer(const Duration(seconds: 5), () {
      if (_wantLocation) unawaited(_listen(recording: recording));
    });
  }

  Future<void> _stopListening() async {
    _wantLocation = false;
    _retry?.cancel();
    final sub = _sub;
    _sub = null;
    await sub?.cancel();
  }

  void _onFix(Fix fix) {
    lastFix = fix;
    locationError = null;
    final wasPaused = engine.autoPaused;
    engine.onFix(fix, now());
    if (engine.autoPaused != wasPaused) unawaited(_saveClock());
    // Waking from an automatic pause adds two points at once.
    while (id != null && _stored < engine.points.length) {
      final current = id!, seq = _stored++, p = engine.points[seq];
      final distance = engine.distance, mocked = engine.mocked;
      unawaited(_write(() => store.addPoint(current, seq, p, distance, mocked)));
    }
    _changes.add(null);
  }

  Future<void> _write(Future<void> Function() job) => _writes = _writes
      .then((_) => job())
      .then<void>(
        (_) => storageError = null,
        onError: (Object e) {
          storageError = e;
          _changes.add(null);
        },
      );
}
