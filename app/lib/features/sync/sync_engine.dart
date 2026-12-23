import 'dart:async';
import 'dart:math' as math;

import 'local_store.dart';

/// Thrown by a gateway when trying again cannot help, such as failed validation.
class PermanentSyncError implements Exception {
  const PermanentSyncError(this.message);
  final String message;
  @override
  String toString() => message;
}

/// The server operations sync needs. Any other exception is treated as temporary.
abstract interface class SyncGateway {
  /// Returns `created`, `exists` or `deleted`.
  Future<String> upload(Map<String, Object?> payload);

  /// Returns `updated`, `conflict` or `missing`.
  Future<String> edit(PendingEdit edit);
  Future<void> delete(String activityId);
  Future<void> uploadPhoto(PendingPhoto photo);

  /// The saved activity and its exact route, or null if it is gone.
  Future<({Map<String, dynamic> card, List<String> track})?> fetch(String activityId);
}

class SyncReport {
  int uploaded = 0, waiting = 0;
  final List<String> conflicts = [], rejected = [];
}

/// Moves queued work to the server. Safe to call at any time and as often as you like:
/// runs never overlap, uploads carry their own id, and nothing local is removed until the
/// server has confirmed it.
class SyncEngine {
  SyncEngine(this.store, this.gateway, {int Function()? now})
    : now = now ?? (() => DateTime.now().millisecondsSinceEpoch);

  final LocalStore store;
  final SyncGateway gateway;
  final int Function() now;
  Future<SyncReport>? _running;

  Future<SyncReport> run(String userId) => _running ??= _run(userId).whenComplete(() => _running = null);

  /// 30 s, 1 min, 2 min ... up to an hour.
  static int backoffMs(int attempts) => math.min(3600000, 30000 * math.pow(2, math.min(attempts, 7)).toInt());

  Future<SyncReport> _run(String userId) async {
    final report = SyncReport();
    for (final r in await store.dueRecordings(userId, now())) {
      try {
        final status = await gateway.upload({
          'id': r.id,
          'sport': r.sport.name,
          'title': r.title,
          'description': r.description,
          'visibility': r.visibility,
          'started_ms': r.startedMs,
          'ended_ms': r.endedMs,
          'duration_s': r.activeMs ~/ 1000,
          'mocked': r.mocked,
          'points': [for (final p in await store.points(r.id)) p.toWire()],
        });
        if (status != 'deleted') {
          final saved = await gateway.fetch(r.id);
          // Uploaded but unreadable: keep the recording and look again later.
          if (saved == null) throw StateError('The saved activity could not be read back');
          await store.cache(userId, saved.card, track: saved.track);
          await store.db.delete('recordings', where: 'id = ?', whereArgs: [r.id]);
        } else {
          await store.deleteRecording(r.id);
        }
        report.uploaded++;
      } on PermanentSyncError catch (e) {
        await store.reject(r.id, e.message);
        report.rejected.add(r.id);
      } catch (e) {
        await store.retryLater('recordings', 'id', r.id, now() + backoffMs(r.attempts), '$e');
        report.waiting++;
      }
    }
    for (final (:edit, :attempts) in await store.dueEdits(userId, now())) {
      try {
        if (edit.delete) {
          await gateway.delete(edit.activityId);
          await store.uncache(edit.activityId);
        } else {
          final status = await gateway.edit(edit);
          if (status == 'conflict') report.conflicts.add(edit.activityId);
          final saved = status == 'missing' ? null : await gateway.fetch(edit.activityId);
          saved == null
              ? await store.uncache(edit.activityId)
              : await store.cache(userId, saved.card, track: saved.track);
        }
        await store.clearEdit(edit.activityId);
      } on PermanentSyncError {
        report.conflicts.add(edit.activityId);
        await store.clearEdit(edit.activityId);
      } catch (_) {
        await store.retryLater('edits', 'activity_id', edit.activityId, now() + backoffMs(attempts));
        report.waiting++;
      }
    }
    for (final (:photo, :attempts) in await store.duePhotos(userId, now())) {
      try {
        await gateway.uploadPhoto(photo);
        await store.clearPhoto(photo.id);
      } on PermanentSyncError {
        await store.clearPhoto(photo.id);
        report.rejected.add(photo.id);
      } catch (_) {
        await store.retryLater('photos', 'id', photo.id, now() + backoffMs(attempts));
        report.waiting++;
      }
    }
    return report;
  }
}
