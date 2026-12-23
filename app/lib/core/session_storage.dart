import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

/// Keeps the session in the Android Keystore or iOS Keychain instead of plain preferences.
class SecureSessionStorage extends LocalStorage {
  static const _key = 'paceon.session';
  // Readable after the first unlock, so a recording can finish saving with the screen locked.
  final _store = const FlutterSecureStorage(
    iOptions: IOSOptions(accessibility: KeychainAccessibility.first_unlock_this_device),
  );

  @override
  Future<void> initialize() async {}

  @override
  Future<bool> hasAccessToken() async => await accessToken() != null;

  @override
  Future<String?> accessToken() async {
    try {
      return await _store.read(key: _key);
    } catch (_) {
      // Keys can be lost when a phone is restored from another one. Ask to sign in again.
      await _store.delete(key: _key);
      return null;
    }
  }

  @override
  Future<void> persistSession(String session) => _store.write(key: _key, value: session);

  @override
  Future<void> removePersistedSession() => _store.delete(key: _key);
}
