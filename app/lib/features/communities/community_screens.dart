import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/db.dart';
import '../../core/providers.dart';
import '../../core/sport.dart';
import '../../core/theme.dart';
import '../../core/widgets/ui.dart';
import '../social/athlete_tile.dart';
import '../social/report_sheet.dart';
import '../social/social_repository.dart';

final communityProvider = FutureProvider.autoDispose
    .family<({JsonRow? community, List<JsonRow> events, List<Athlete> members}), String>((ref, id) async {
      final db = ref.watch(supabaseProvider);
      final (c, e, m) = await (
        db.from('community_cards').select().eq('id', id).maybeSingle(),
        db
            .from('event_cards')
            .select()
            .eq('community_id', id)
            .gt('starts_at', DateTime.now().toUtc().toIso8601String())
            .order('starts_at', ascending: true)
            .limit(20),
        db
            .from('community_members')
            .select('profiles!community_members_user_id_fkey(id,username,display_name,avatar_path,is_private)')
            .eq('community_id', id)
            .order('joined_at', ascending: true)
            .limit(50),
      ).wait;
      return (
        community: c,
        events: e,
        members: [
          for (final r in m)
            if (r['profiles'] != null) Athlete.fromJson(r['profiles']),
        ],
      );
    });

class CommunityCard extends StatelessWidget {
  const CommunityCard(this.c, {super.key});
  final JsonRow c;

  @override
  Widget build(BuildContext context) {
    final sport = c['sport'] == null ? null : Sport.parse(c['sport']), n = c['members'];
    return Panel(
      onTap: () => context.push('/community/${c['id']}'),
      child: Row(
        children: [
          Icon(
            sport == null ? Icons.groups_rounded : sportIcon(sport),
            size: 28,
            color: sport == null ? context.colors.muted : context.colors.sport(sport),
          ),
          const SizedBox(width: 14),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(c['name'], style: context.text.titleMedium),
                Text(
                  ['$n ${n == 1 ? 'member' : 'members'}', if ((c['city'] as String).isNotEmpty) c['city']].join(', '),
                  style: context.text.labelMedium,
                ),
              ],
            ),
          ),
          if (c['joined'] == true) Icon(Icons.check_rounded, color: context.colors.voltInk, semanticLabel: 'Joined'),
        ],
      ),
    );
  }
}

class EventCard extends ConsumerStatefulWidget {
  const EventCard(this.e, {super.key, this.onChanged, this.showCommunity = true});
  final JsonRow e;
  final VoidCallback? onChanged;
  final bool showCommunity;
  @override
  ConsumerState<EventCard> createState() => _EventCardState();
}

class _EventCardState extends ConsumerState<EventCard> {
  late bool _going = widget.e['going'];
  late int _n = widget.e['attendees'];

  @override
  Widget build(BuildContext context) {
    final e = widget.e,
        at = DateTime.parse(e['starts_at']).toLocal(),
        db = ref.read(supabaseProvider),
        me = ref.watch(userIdProvider);
    return Panel(
      onTap: widget.showCommunity ? () => context.push('/community/${e['community_id']}') : null,
      child: Row(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          SizedBox(
            width: 48,
            child: Column(
              children: [
                Text(DateFormat('d').format(at), style: display(32, color: context.colors.ink)),
                Text(DateFormat('MMM').format(at), style: context.text.labelMedium),
              ],
            ),
          ),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(e['title'], style: context.text.titleMedium),
                Text(
                  '${DateFormat('EEEE').add_jm().format(at)}, ${e['meeting_place']}',
                  style: context.text.bodyMedium,
                ),
                if ((e['description'] as String).isNotEmpty) Text(e['description'], style: context.text.bodySmall),
                Text(
                  ['$_n going', if (widget.showCommunity) e['community_name']].join(', '),
                  style: context.text.labelMedium,
                ),
                const SizedBox(height: 8),
                Wrap(
                  spacing: 8,
                  children: [
                    ActionButton(
                      _going ? 'Cancel my place' : 'I am going',
                      expand: false,
                      outlined: _going,
                      onPressed: () async {
                        _going
                            ? await db.from('event_attendees').delete().eq('event_id', e['id']).eq('user_id', me!)
                            : await db.from('event_attendees').insert({'event_id': e['id']});
                        if (mounted) {
                          setState(() {
                            _going = !_going;
                            _n += _going ? 1 : -1;
                          });
                        }
                      },
                    ),
                    if (e['creator_id'] == me && widget.onChanged != null)
                      ActionButton(
                        'Delete',
                        expand: false,
                        danger: true,
                        onPressed: () async {
                          if (!await confirm(
                            context,
                            title: 'Delete this event?',
                            body: 'People who are going will no longer see it.',
                            action: 'Delete',
                          )) {
                            return;
                          }
                          await db.from('events').delete().eq('id', e['id']);
                          widget.onChanged!();
                        },
                      ),
                  ],
                ),
              ],
            ),
          ),
        ],
      ),
    );
  }
}

class CommunityScreen extends ConsumerWidget {
  const CommunityScreen({super.key, required this.id});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(communityProvider(id)), db = ref.read(supabaseProvider), me = ref.watch(userIdProvider);
    final own = value.value?.community?['owner_id'] == me;
    void refresh() => ref.invalidate(communityProvider(id));
    return Scaffold(
      appBar: AppBar(
        title: const Text('Community'),
        actions: [
          if (value.value?.community != null)
            own
                ? IconButton(
                    tooltip: 'Delete community',
                    icon: const Icon(Icons.delete_outline_rounded),
                    onPressed: () => attempt(context, () async {
                      if (!await confirm(
                        context,
                        title: 'Delete this community?',
                        body: 'Its members and events are removed for everyone.',
                        action: 'Delete',
                      )) {
                        return;
                      }
                      await db.from('communities').delete().eq('id', id);
                      if (context.mounted) context.pop();
                    }),
                  )
                : IconButton(
                    tooltip: 'Report community',
                    icon: const Icon(Icons.flag_outlined),
                    onPressed: () => showReportSheet(context, type: 'community', id: id),
                  ),
        ],
      ),
      body: AsyncView(
        value,
        onRetry: refresh,
        builder: (d) {
          final c = d.community;
          if (c == null) {
            return const Notice(
              icon: Icons.groups_rounded,
              title: 'Community not available',
              body: 'It may have been deleted.',
            );
          }
          final joined = c['joined'] as bool;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              Text(c['name'], style: context.text.displaySmall),
              const SizedBox(height: 6),
              Text(
                [
                  if (c['sport'] != null) Sport.parse(c['sport']).label else 'All sports',
                  if ((c['city'] as String).isNotEmpty) c['city'],
                ].join(', '),
                style: context.text.labelMedium,
              ),
              if ((c['description'] as String).isNotEmpty)
                Padding(
                  padding: const EdgeInsets.only(top: 12),
                  child: Text(c['description'], style: context.text.bodyLarge),
                ),
              const SizedBox(height: 16),
              if (!own)
                ActionButton(
                  joined ? 'Leave community' : 'Join community',
                  outlined: joined,
                  onPressed: () async {
                    joined
                        ? await db.from('community_members').delete().eq('community_id', id).eq('user_id', me!)
                        : await db.from('community_members').insert({'community_id': id});
                    refresh();
                  },
                ),
              SectionTitle(
                'Events',
                action: own ? 'Add event' : null,
                onAction: () async {
                  await showModalBottomSheet<void>(
                    context: context,
                    isScrollControlled: true,
                    builder: (_) => _EventSheet(id),
                  );
                  refresh();
                },
              ),
              if (d.events.isEmpty)
                Text('Nothing planned yet.', style: context.text.bodyMedium!.copyWith(color: context.colors.muted)),
              for (final e in d.events)
                Padding(
                  padding: const EdgeInsets.only(bottom: 12),
                  child: EventCard(e, key: ValueKey(e['id']), showCommunity: false, onChanged: refresh),
                ),
              SectionTitle('${c['members']} ${c['members'] == 1 ? 'member' : 'members'}'),
              for (final a in d.members) AthleteTile(a, trailing: const SizedBox.shrink()),
            ],
          );
        },
      ),
    );
  }
}

class _EventSheet extends ConsumerStatefulWidget {
  const _EventSheet(this.communityId);
  final String communityId;
  @override
  ConsumerState<_EventSheet> createState() => _EventSheetState();
}

class _EventSheetState extends ConsumerState<_EventSheet> {
  final _form = GlobalKey<FormState>(),
      _title = TextEditingController(),
      _place = TextEditingController(),
      _about = TextEditingController();
  DateTime _at = DateUtils.dateOnly(DateTime.now()).add(const Duration(days: 7, hours: 7));

  @override
  void dispose() {
    _title.dispose();
    _place.dispose();
    _about.dispose();
    super.dispose();
  }

  Future<void> _pick() async {
    final d = await showDatePicker(
      context: context,
      firstDate: DateTime.now(),
      lastDate: DateTime.now().add(const Duration(days: 365)),
      initialDate: _at,
    );
    if (d == null || !mounted) return;
    final t = await showTimePicker(context: context, initialTime: TimeOfDay.fromDateTime(_at));
    if (t != null) setState(() => _at = DateTime(d.year, d.month, d.day, t.hour, t.minute));
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    if (_at.isBefore(DateTime.now())) return showMessage(context, 'Choose a time in the future.');
    await ref.read(supabaseProvider).from('events').insert({
      'community_id': widget.communityId,
      'title': _title.text.trim(),
      'meeting_place': _place.text.trim(),
      'description': _about.text.trim(),
      'starts_at': _at.toUtc().toIso8601String(),
    });
    if (mounted) Navigator.pop(context);
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Form(
      key: _form,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            TextFormField(
              controller: _title,
              maxLength: 80,
              validator: (v) => (v ?? '').trim().length < 3 ? 'Use at least 3 characters' : null,
              decoration: const InputDecoration(labelText: 'Event name'),
            ),
            TextFormField(
              controller: _place,
              maxLength: 120,
              validator: (v) => (v ?? '').trim().length < 2 ? 'Say where to meet' : null,
              decoration: const InputDecoration(
                labelText: 'Meeting place',
                helperText: 'Everyone on Paceon can see this.',
              ),
            ),
            const SizedBox(height: 8),
            TextFormField(
              controller: _about,
              maxLength: 1000,
              minLines: 2,
              maxLines: 5,
              decoration: const InputDecoration(labelText: 'Details (optional)'),
            ),
            SizedBox(
              width: double.infinity,
              child: OutlinedButton.icon(
                onPressed: _pick,
                icon: const Icon(Icons.event_rounded),
                label: Text(DateFormat('EEE d MMM y, ').add_jm().format(_at)),
              ),
            ),
            const SizedBox(height: 12),
            ActionButton('Add event', onPressed: _save),
          ],
        ),
      ),
    ),
  );
}

class NewCommunityScreen extends ConsumerStatefulWidget {
  const NewCommunityScreen({super.key});
  @override
  ConsumerState<NewCommunityScreen> createState() => _NewCommunityState();
}

class _NewCommunityState extends ConsumerState<NewCommunityScreen> {
  final _form = GlobalKey<FormState>(),
      _name = TextEditingController(),
      _about = TextEditingController(),
      _city = TextEditingController();
  Sport? _sport;

  @override
  void dispose() {
    _name.dispose();
    _about.dispose();
    _city.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('New community')),
    body: Form(
      key: _form,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextFormField(
            controller: _name,
            maxLength: 60,
            validator: (v) => (v ?? '').trim().length < 3 ? 'Use at least 3 characters' : null,
            decoration: const InputDecoration(labelText: 'Name'),
          ),
          TextFormField(
            controller: _about,
            maxLength: 500,
            minLines: 2,
            maxLines: 5,
            decoration: const InputDecoration(labelText: 'What is it about?', alignLabelWithHint: true),
          ),
          TextFormField(
            controller: _city,
            maxLength: 80,
            decoration: const InputDecoration(labelText: 'Town or city (optional)'),
          ),
          SportFilter(
            value: _sport,
            onChanged: (s) => setState(() => _sport = s),
            padding: const EdgeInsets.symmetric(vertical: 8),
          ),
          const SizedBox(height: 16),
          ActionButton(
            'Create community',
            onPressed: () async {
              if (!_form.currentState!.validate()) return;
              final r = await ref
                  .read(supabaseProvider)
                  .from('communities')
                  .insert({
                    'name': _name.text.trim(),
                    'description': _about.text.trim(),
                    'city': _city.text.trim(),
                    'sport': _sport?.name,
                  })
                  .select('id')
                  .single();
              if (context.mounted) context.pushReplacement('/community/${r['id']}');
            },
          ),
        ],
      ),
    ),
  );
}
