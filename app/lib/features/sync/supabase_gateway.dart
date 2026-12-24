import 'dart:io';

import 'package:supabase_flutter/supabase_flutter.dart';

import 'local_store.dart';
import 'sync_engine.dart';

class SupabaseGateway implements SyncGateway {
  SupabaseGateway(this.db);
  final SupabaseClient db;

  /// Data errors (class 22 and 23) will fail the same way every time. Expired sessions,
  /// rate limits, timeouts and server faults will not, so those stay queued.
  static bool isPermanent(PostgrestException e) => RegExp(r'^(22|23)\w{3}$').hasMatch(e.code ?? '');

  Future<T> _guard<T>(Future<T> Function() job) async {
    try {
      return await job();
    } on PostgrestException catch (e) {
      if (isPermanent(e)) throw PermanentSyncError(e.message);
      rethrow;
    }
  }

  @override
  Future<String> upload(Map<String, Object?> payload) =>
      _guard(() async => (await db.rpc('sync_activity', params: {'payload': payload}))['status'] as String);

  @override
  Future<String> edit(PendingEdit e) => _guard(
    () async =>
        (await db.rpc(
              'update_activity',
              params: {
                'p_id': e.activityId,
                'p_title': e.title,
                'p_description': e.description,
                'p_visibility': e.visibility,
                'p_base': e.base,
              },
            ))['status']
            as String,
  );

  @override
  Future<void> delete(String id) => _guard(() async {
    final photos = await db.from('activity_photos').select('path').eq('activity_id', id);
    if (photos.isNotEmpty) {
      await db.storage.from('activity-photos').remove([for (final p in photos) p['path'] as String]);
    }
    await db.from('activities').delete().eq('id', id);
  });

  @override
  Future<void> uploadPhoto(PendingPhoto p) => _guard(() async {
    final file = File(p.file);
    if (!file.existsSync()) throw const PermanentSyncError('The photo is no longer on this phone');
    final png = p.file.toLowerCase().endsWith('.png');
    final path = '${db.auth.currentUser!.id}/${p.activityId}/${p.id}.${png ? 'png' : 'jpg'}';
    try {
      await db.storage
          .from('activity-photos')
          .upload(path, file, fileOptions: FileOptions(contentType: png ? 'image/png' : 'image/jpeg'));
    } on StorageException catch (e) {
      // Already stored by an attempt whose reply was lost.
      if (e.statusCode != '409' && e.error != 'Duplicate') rethrow;
    }
    try {
      await db.from('activity_photos').insert({'activity_id': p.activityId, 'path': path});
    } on PostgrestException catch (e) {
      if (e.code != '23505') rethrow;
    }
    final place = p.place;
    if (place != null) {
      await db.rpc('place_photo', params: {'p_path': path, 'p_lat': place.lat, 'p_lng': place.lng});
    }
    file.deleteSync();
  });

  @override
  Future<({Map<String, dynamic> card, List<String> track})?> fetch(String id) async {
    final card = await db.from('activity_cards').select().eq('id', id).maybeSingle();
    if (card == null) return null;
    final track = await db.from('activity_tracks').select('polylines').eq('activity_id', id).maybeSingle();
    return (card: card, track: List<String>.from(track?['polylines'] ?? const []));
  }
}
