import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/db.dart';
import '../../core/format.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/avatar.dart';
import '../../core/widgets/ui.dart';
import '../social/notifications_screen.dart';
import '../social/report_sheet.dart';
import '../social/social_repository.dart';

final conversationsProvider = FutureProvider.autoDispose<List<Map<String, dynamic>>>((ref) async {
  ref.watch(arrivalsProvider('messages'));
  return ref.watch(supabaseProvider).rows('list_conversations');
});

class ConversationsScreen extends ConsumerWidget {
  const ConversationsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(title: const Text('Messages')),
    body: AsyncView(
      ref.watch(conversationsProvider),
      onRetry: () => ref.invalidate(conversationsProvider),
      builder: (list) => list.isEmpty
          ? const Notice(
              icon: Icons.mail_outline_rounded,
              title: 'No messages yet',
              body: 'Open the profile of someone who follows you to write to them.',
            )
          : ListView.builder(
              itemCount: list.length,
              itemBuilder: (context, i) {
                final c = list[i], unread = c['unread'] as int;
                return ListTile(
                  contentPadding: const EdgeInsets.symmetric(horizontal: 16, vertical: 4),
                  leading: Avatar(name: c['display_name'], path: c['avatar_path'], size: 48),
                  title: Text(c['display_name'], maxLines: 1, overflow: TextOverflow.ellipsis),
                  subtitle: Text(
                    '${c['mine'] ? 'You: ' : ''}${c['body']}',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: unread > 0 ? context.text.titleSmall : null,
                  ),
                  trailing: Column(
                    mainAxisAlignment: MainAxisAlignment.center,
                    crossAxisAlignment: CrossAxisAlignment.end,
                    children: [
                      Text(formatAgo(DateTime.parse(c['created_at'])), style: context.text.labelMedium),
                      if (unread > 0) ...[
                        const SizedBox(height: 4),
                        Badge(
                          backgroundColor: Palette.volt,
                          textColor: Palette.onVolt,
                          label: Text('$unread', semanticsLabel: '$unread unread'),
                        ),
                      ],
                    ],
                  ),
                  onTap: () async {
                    await context.push('/messages/${c['id']}');
                    ref.invalidate(conversationsProvider);
                  },
                );
              },
            ),
    ),
  );
}

class ChatScreen extends ConsumerStatefulWidget {
  const ChatScreen({super.key, required this.athleteId});
  final String athleteId;
  @override
  ConsumerState<ChatScreen> createState() => _ChatState();
}

class _ChatState extends ConsumerState<ChatScreen> {
  late final _db = ref.read(supabaseProvider);
  late final _me = ref.read(userIdProvider)!;
  final _text = TextEditingController(), _scroll = ScrollController();
  List<Map<String, dynamic>>? _messages; // newest first
  Object? _error;
  bool _more = true, _loadingMore = false, _sending = false;

  @override
  void initState() {
    super.initState();
    unawaited(_load());
    _scroll.addListener(() {
      if (_scroll.position.extentAfter < 200) unawaited(_older());
    });
  }

  @override
  void dispose() {
    _text.dispose();
    _scroll.dispose();
    super.dispose();
  }

  Future<List<Map<String, dynamic>>> _page(String? before) {
    final them = widget.athleteId;
    var q = _db
        .from('messages')
        .select()
        .or('and(sender_id.eq.$_me,recipient_id.eq.$them),and(sender_id.eq.$them,recipient_id.eq.$_me)');
    if (before != null) q = q.lt('created_at', before);
    return q.order('created_at', ascending: false).limit(40);
  }

  Future<void> _load() async {
    try {
      final page = await _page(null);
      await _db
          .from('messages')
          .update({'read_at': DateTime.now().toUtc().toIso8601String()})
          .eq('sender_id', widget.athleteId)
          .eq('recipient_id', _me)
          .isFilter('read_at', null);
      if (!mounted) return;
      setState(() {
        _messages = page;
        _more = page.length == 40;
        _error = null;
      });
    } catch (e) {
      if (mounted) setState(() => _error = e);
    }
  }

  Future<void> _older() async {
    if (_loadingMore || !_more || (_messages?.isEmpty ?? true)) return;
    _loadingMore = true;
    await attempt(context, () async {
      final page = await _page(_messages!.last['created_at']);
      if (!mounted) return;
      setState(() {
        _messages!.addAll(page);
        _more = page.length == 40;
      });
    });
    _loadingMore = false;
  }

  Future<void> _send() async {
    final body = _text.text.trim();
    if (body.isEmpty || _sending) return;
    setState(() => _sending = true);
    final ok = await attempt(context, () async {
      final m = await _db.rpc('send_message', params: {'p_to': widget.athleteId, 'p_body': body});
      if (mounted) setState(() => (_messages ??= []).insert(0, Map<String, dynamic>.from(m)));
    });
    if (!mounted) return;
    if (ok) _text.clear();
    setState(() => _sending = false);
  }

  @override
  Widget build(BuildContext context) {
    ref.listen(arrivalsProvider('messages'), (_, _) => _load());
    final p = ref.watch(profileProvider(widget.athleteId)).value, c = context.colors, messages = _messages;
    return Scaffold(
      appBar: AppBar(
        title: InkWell(
          onTap: () => context.push('/athlete/${widget.athleteId}'),
          child: Row(
            children: [
              if (p != null) Avatar(name: p.name, path: p.avatarPath, size: 32),
              const SizedBox(width: 10),
              Flexible(child: Text(p?.name ?? '', overflow: TextOverflow.ellipsis)),
            ],
          ),
        ),
      ),
      body: SafeArea(
        child: Column(
          children: [
            Expanded(
              child: messages == null
                  ? (_error == null ? const SkeletonList(itemHeight: 44) : ErrorNotice(_error!, onRetry: _load))
                  : messages.isEmpty
                  ? const Notice(
                      icon: Icons.waving_hand_outlined,
                      title: 'Say hello',
                      body: 'Plan a run, compare routes, or just say well done.',
                    )
                  : ListView.builder(
                      controller: _scroll,
                      reverse: true,
                      padding: const EdgeInsets.all(16),
                      itemCount: messages.length,
                      itemBuilder: (context, i) {
                        final m = messages[i], mine = m['sender_id'] == _me;
                        return Align(
                          alignment: mine ? Alignment.centerRight : Alignment.centerLeft,
                          child: Semantics(
                            label: mine ? 'You' : p?.name,
                            child: GestureDetector(
                              onLongPress: mine ? null : () => showReportSheet(context, type: 'message', id: m['id']),
                              child: Container(
                                margin: const EdgeInsets.only(bottom: 8),
                                constraints: BoxConstraints(maxWidth: MediaQuery.sizeOf(context).width * .78),
                                padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 10),
                                decoration: BoxDecoration(
                                  color: mine ? Palette.volt : c.raised,
                                  borderRadius: BorderRadius.circular(14),
                                ),
                                child: Column(
                                  crossAxisAlignment: CrossAxisAlignment.end,
                                  children: [
                                    Text(
                                      m['body'],
                                      style: context.text.bodyLarge!.copyWith(color: mine ? Palette.onVolt : c.ink),
                                    ),
                                    Text(
                                      formatAgo(DateTime.parse(m['created_at'])),
                                      style: context.text.labelSmall!.copyWith(
                                        color: mine ? Palette.onVolt.withValues(alpha: .75) : c.muted,
                                      ),
                                    ),
                                  ],
                                ),
                              ),
                            ),
                          ),
                        );
                      },
                    ),
            ),
            Padding(
              padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
              child: Row(
                crossAxisAlignment: CrossAxisAlignment.end,
                children: [
                  Expanded(
                    child: TextField(
                      controller: _text,
                      minLines: 1,
                      maxLines: 5,
                      maxLength: 2000,
                      textCapitalization: TextCapitalization.sentences,
                      decoration: const InputDecoration(hintText: 'Message', counterText: ''),
                    ),
                  ),
                  IconButton(
                    tooltip: 'Send',
                    onPressed: _sending ? null : _send,
                    color: c.voltInk,
                    icon: const Icon(Icons.send_rounded),
                  ),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}
