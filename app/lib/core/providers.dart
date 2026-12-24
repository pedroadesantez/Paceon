import 'dart:async';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:material_ui/material_ui.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:supabase_flutter/supabase_flutter.dart';
import 'package:uuid/uuid.dart';

import '../features/record/location_source.dart';
import '../features/record/record_options.dart';
import '../features/record/recorder.dart';
import '../features/record/voice.dart';
import '../features/sync/local_store.dart';
import '../features/sync/supabase_gateway.dart';
import '../features/sync/sync_engine.dart';
import 'errors.dart';
import 'format.dart';

/// Opened in `main` before the first frame.
final storeProvider = Provider<LocalStore>((_) => throw StateError('storeProvider must be overridden'));
final supabaseProvider = Provider<SupabaseClient>((_) => Supabase.instance.client);

/// The signed-in user's id, or null.
class UserIdNotifier extends Notifier<String?> {
  @override
  String? build() {
    final auth = ref.watch(supabaseProvider).auth;
    final sub = auth.onAuthStateChange.listen((s) => state = s.session?.user.id, onError: (_) {});
    ref.onDispose(sub.cancel);
    return auth.currentUser?.id;
  }
}

final userIdProvider = NotifierProvider<UserIdNotifier, String?>(UserIdNotifier.new);

/// Your own profile and settings.
class Me {
  const Me({required this.profile, required this.settings});
  final Map<String, dynamic> profile, settings;

  String get id => profile['id'];
  String get username => profile['username'];
  String get displayName => profile['display_name'];
  String? get avatarPath => profile['avatar_path'];
  bool get isPrivate => profile['is_private'] ?? false;
  Units get units => Units(imperial: settings['units'] == 'imperial');
  String get defaultVisibility => settings['default_visibility'] ?? 'followers';
  int get hideRadius => settings['hide_radius_m'] ?? 200;
  ThemeMode get theme => ThemeMode.values.byName(settings['theme'] ?? 'system');
}

const settingsColumns =
    'units,theme,timezone,default_visibility,hide_radius_m,notify_follows,notify_kudos,notify_comments,notify_challenges,notify_achievements';

/// Null means signed in but without a profile yet. Works offline from the last saved copy.
class MeNotifier extends AsyncNotifier<Me?> {
  @override
  Future<Me?> build() async {
    final uid = ref.watch(userIdProvider);
    if (uid == null) return null;
    final db = ref.watch(supabaseProvider), store = ref.watch(storeProvider);
    try {
      final profile = await db.rpc('get_profile', params: {'p_id': uid});
      if (profile == null) return null;
      final settings = await db.from('user_settings').select(settingsColumns).eq('user_id', uid).single();
      await store.put('$uid/me', {'profile': profile, 'settings': settings});
      return Me(profile: Map.from(profile), settings: settings);
    } catch (e) {
      final saved = await store.get('$uid/me');
      if (saved == null || !isOffline(e)) rethrow;
      return Me(profile: Map.from(saved['profile']), settings: Map.from(saved['settings']));
    }
  }

  Future<void> saveSettings(Map<String, Object?> change) async {
    final uid = ref.read(userIdProvider)!;
    await ref.read(supabaseProvider).from('user_settings').update(change).eq('user_id', uid);
    await refresh();
  }

  Future<void> refresh() async {
    ref.invalidateSelf();
    await future;
  }
}

final meProvider = AsyncNotifierProvider<MeNotifier, Me?>(MeNotifier.new);
final unitsProvider = Provider<Units>((ref) => ref.watch(meProvider).value?.units ?? const Units());
final themeModeProvider = Provider<ThemeMode>((ref) => ref.watch(meProvider).value?.theme ?? ThemeMode.system);

final recorderProvider = Provider<Recorder>((ref) {
  final r = Recorder(store: ref.watch(storeProvider), source: DeviceLocation(), newId: const Uuid().v4);
  final coach = VoiceCoach(r, say: DeviceVoice().say, units: () => ref.read(unitsProvider));
  ref.listen(recordOptionsProvider, (_, next) {
    final o = next.value ?? RecordOptionsNotifier.defaults;
    r.autoPause = o.autoPause;
    coach.enabled = o.voice;
  }, fireImmediately: true);
  ref.onDispose(() {
    unawaited(coach.dispose());
    unawaited(r.dispose());
  });
  return r;
});

/// Bumped when activities change, so lists and statistics know to reload.
class Revision extends Notifier<int> {
  @override
  int build() => 0;
  void bump() => state++;
}

final activityRevision = NotifierProvider<Revision, int>(Revision.new);

typedef SyncStatus = ({int pending, bool running, List<String> conflicts});

/// Runs sync when something is queued, when the network returns, on resume and every minute.
class SyncNotifier extends Notifier<SyncStatus> with WidgetsBindingObserver {
  SyncEngine? _engine;

  @override
  SyncStatus build() {
    final uid = ref.watch(userIdProvider);
    if (uid == null) return (pending: 0, running: false, conflicts: const []);
    _engine = SyncEngine(ref.watch(storeProvider), SupabaseGateway(ref.watch(supabaseProvider)));
    final net = Connectivity().onConnectivityChanged.listen((r) {
      if (!r.contains(ConnectivityResult.none)) unawaited(syncNow());
    });
    final timer = Timer.periodic(const Duration(minutes: 1), (_) => unawaited(sync()));
    WidgetsBinding.instance.addObserver(this);
    ref.onDispose(() {
      unawaited(net.cancel());
      timer.cancel();
      WidgetsBinding.instance.removeObserver(this);
    });
    unawaited(Future.microtask(syncNow));
    return (pending: 0, running: false, conflicts: const []);
  }

  @override
  void didChangeAppLifecycleState(AppLifecycleState state) {
    if (state == AppLifecycleState.resumed) unawaited(syncNow());
  }

  /// Ignores backoff. For the athlete's own request or a fresh connection.
  Future<void> syncNow() async {
    final uid = ref.read(userIdProvider);
    if (uid == null) return;
    await ref.read(storeProvider).retryNow(uid);
    await sync();
  }

  Future<void> sync() async {
    final uid = ref.read(userIdProvider), store = ref.read(storeProvider);
    if (uid == null || _engine == null) return;
    final before = await store.pendingCount(uid);
    if (!ref.mounted) return;
    if (before == 0) {
      if (state.pending != 0) state = (pending: 0, running: false, conflicts: state.conflicts);
      return;
    }
    state = (pending: before, running: true, conflicts: const []);
    final report = await _engine!.run(uid);
    final after = await store.pendingCount(uid);
    if (!ref.mounted) return;
    state = (pending: after, running: false, conflicts: report.conflicts);
    if (after != before || report.conflicts.isNotEmpty) ref.read(activityRevision.notifier).bump();
  }
}

final syncProvider = NotifierProvider<SyncNotifier, SyncStatus>(SyncNotifier.new);
