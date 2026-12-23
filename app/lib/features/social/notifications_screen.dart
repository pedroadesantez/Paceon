import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:supabase_flutter/supabase_flutter.dart';

import '../../core/format.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/avatar.dart';
import '../../core/widgets/ui.dart';

class AppNotification {
  AppNotification.fromJson(Map<String, dynamic> j)
    : id = j['id'],
      type = j['type'],
      actorId = j['actor_id'],
      actorName = j['actor']?['display_name'],
      actorAvatar = j['actor']?['avatar_path'],
      activityId = j['activity_id'],
      activityTitle = j['activities']?['title'],
      challengeId = j['challenge_id'],
      challengeTitle = j['challenges']?['title'],
      achievementName = j['achievements']?['name'],
      createdAt = DateTime.parse(j['created_at']),
      read = j['read_at'] != null;
  final String id, type;
  final String? actorId,
      actorName,
      actorAvatar,
      activityId,
      activityTitle,
      challengeId,
      challengeTitle,
      achievementName;
  final DateTime createdAt;
  final bool read;

  String get text => switch (type) {
    'follow' => '$actorName started following you',
    'follow_request' => '$actorName asked to follow you',
    'follow_accepted' => '$actorName accepted your follow request',
    'kudos' => '$actorName gave kudos to $activityTitle',
    'comment' => '$actorName commented on $activityTitle',
    'challenge' => 'You completed $challengeTitle',
    _ => 'Achievement unlocked: $achievementName',
  };

  String get target => switch (type) {
    'follow' || 'follow_accepted' => '/athlete/$actorId',
    'follow_request' => '/requests',
    'kudos' || 'comment' => '/activity/$activityId',
    'challenge' => '/challenge/$challengeId',
    _ => '/achievements',
  };
}

/// Fires when a row addressed to me arrives. RLS limits what Realtime delivers.
final arrivalsProvider = StreamProvider.family<int, String>((ref, table) {
  final uid = ref.watch(userIdProvider), db = ref.watch(supabaseProvider);
  if (uid == null) return const Stream.empty();
  final out = StreamController<int>();
  var n = 0;
  final channel = db
      .channel('$table-$uid')
      .onPostgresChanges(
        event: PostgresChangeEvent.insert,
        schema: 'public',
        table: table,
        filter: PostgresChangeFilter(
          type: PostgresChangeFilterType.eq,
          column: table == 'messages' ? 'recipient_id' : 'user_id',
          value: uid,
        ),
        callback: (_) => out.add(++n),
      )
      .subscribe();
  ref.onDispose(() {
    unawaited(db.removeChannel(channel));
    unawaited(out.close());
  });
  return out.stream;
});

final unreadProvider = FutureProvider<int>((ref) async {
  final uid = ref.watch(userIdProvider);
  if (uid == null) return 0;
  ref
    ..watch(arrivalsProvider('notifications'))
    ..watch(activityRevision);
  return ref
      .watch(supabaseProvider)
      .from('notifications')
      .count(CountOption.exact)
      .eq('user_id', uid)
      .isFilter('read_at', null);
});

class NotificationsScreen extends ConsumerStatefulWidget {
  const NotificationsScreen({super.key});
  @override
  ConsumerState<NotificationsScreen> createState() => _NotificationsState();
}

class _NotificationsState extends ConsumerState<NotificationsScreen> {
  final _list = GlobalKey<PagedListState<AppNotification>>();
  late final _db = ref.read(supabaseProvider);
  late final _uid = ref.read(userIdProvider)!;

  Future<List<AppNotification>> _load(List<AppNotification> loaded) async => [
    for (final r
        in await _db
            .from('notifications')
            .select(
              '*,actor:profiles!notifications_actor_id_fkey(display_name,avatar_path),activities(title),challenges(title),achievements(name)',
            )
            .eq('user_id', _uid)
            .order('created_at', ascending: false)
            .range(loaded.length, loaded.length + 29))
      AppNotification.fromJson(r),
  ];

  Future<void> _markRead([String? id]) async {
    var q = _db
        .from('notifications')
        .update({'read_at': DateTime.now().toUtc().toIso8601String()})
        .eq('user_id', _uid)
        .isFilter('read_at', null);
    if (id != null) q = q.eq('id', id);
    await q;
    ref.invalidate(unreadProvider);
  }

  Future<void> _clear() async {
    if (!await confirm(
      context,
      title: 'Clear all notifications?',
      body: 'This removes them for good.',
      action: 'Clear all',
    )) {
      return;
    }
    await _db.from('notifications').delete().eq('user_id', _uid);
    ref.invalidate(unreadProvider);
    await _list.currentState?.refresh();
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(arrivalsProvider('notifications'), (_, _) => _list.currentState?.refresh());
    return Scaffold(
      appBar: AppBar(
        title: const Text('Notifications'),
        actions: [
          IconButton(
            tooltip: 'Mark all as read',
            icon: const Icon(Icons.done_all_rounded),
            onPressed: () => attempt(context, () async {
              await _markRead();
              await _list.currentState?.refresh();
            }),
          ),
          PopupMenuButton<VoidCallback>(
            onSelected: (f) => f(),
            itemBuilder: (_) => [
              PopupMenuItem(
                value: () => context.push('/settings/notifications'),
                child: const Text('Notification settings'),
              ),
              PopupMenuItem(value: () => attempt(context, _clear), child: const Text('Clear all')),
            ],
          ),
        ],
      ),
      body: PagedList<AppNotification>(
        key: _list,
        pageSize: 30,
        gap: 0,
        load: _load,
        empty: const Notice(
          icon: Icons.notifications_none_rounded,
          title: 'Nothing new',
          body: 'Kudos, comments, follows and achievements appear here.',
        ),
        itemBuilder: (context, n) => InkWell(
          onTap: () async {
            if (!n.read) await attempt(context, () => _markRead(n.id));
            if (context.mounted) await context.push(n.target);
            await _list.currentState?.refresh();
          },
          child: Padding(
            padding: const EdgeInsets.symmetric(vertical: 12),
            child: Row(
              children: [
                n.actorName != null
                    ? Avatar(name: n.actorName!, path: n.actorAvatar)
                    : CircleAvatar(
                        backgroundColor: context.colors.raised,
                        foregroundColor: context.colors.voltInk,
                        child: Icon(n.type == 'challenge' ? Icons.emoji_events_outlined : Icons.military_tech_outlined),
                      ),
                const SizedBox(width: 12),
                Expanded(
                  child: Text(
                    n.text,
                    style: n.read ? context.text.bodyMedium : context.text.titleSmall!.copyWith(fontSize: 15),
                  ),
                ),
                const SizedBox(width: 8),
                Text(formatAgo(n.createdAt), style: context.text.labelMedium),
                if (!n.read)
                  Semantics(
                    label: 'Unread',
                    child: Container(
                      margin: const EdgeInsets.only(left: 8),
                      width: 8,
                      height: 8,
                      decoration: BoxDecoration(color: context.colors.voltInk, shape: BoxShape.circle),
                    ),
                  ),
              ],
            ),
          ),
        ),
      ),
    );
  }
}
