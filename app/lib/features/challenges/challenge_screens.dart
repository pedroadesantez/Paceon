import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/db.dart';
import '../../core/format.dart';
import '../../core/providers.dart';
import '../../core/sport.dart';
import '../../core/theme.dart';
import '../../core/widgets/avatar.dart';
import '../../core/widgets/charts.dart';
import '../../core/widgets/ui.dart';
import '../progress/goal_sheet.dart' show parseAmount;

class Challenge {
  Challenge.fromJson(Map<String, dynamic> j)
    : id = j['id'],
      title = j['title'],
      description = j['description'],
      isDistance = j['metric'] == 'distance',
      sport = j['sport'] == null ? null : Sport.parse(j['sport']),
      target = (j['target'] as num).toDouble(),
      startsAt = DateTime.parse(j['starts_at']),
      endsAt = DateTime.parse(j['ends_at']),
      creatorId = j['creator_id'],
      participants = j['participants'],
      joined = j['joined'],
      completed = j['completed_at'] != null,
      progress = (j['progress'] as num).toDouble();
  final String id, title, description;
  final String? creatorId;
  final bool isDistance, joined, completed;
  final Sport? sport;
  final double target, progress;
  final DateTime startsAt, endsAt;
  final int participants;

  String amount(double v, Units u) => isDistance ? u.distanceWithUnit(v, digits: 1) : '${v.toInt()}';

  String time({DateTime? at}) {
    final now = at ?? DateTime.now();
    if (now.isBefore(startsAt)) return 'Starts ${DateFormat('d MMM').format(startsAt.toLocal())}';
    if (!now.isBefore(endsAt)) return 'Ended ${DateFormat('d MMM').format(endsAt.toLocal())}';
    final left = endsAt.difference(now);
    return left.inDays >= 1 ? '${left.inDays} ${left.inDays == 1 ? 'day' : 'days'} left' : '${left.inHours} h left';
  }
}

typedef ChallengeQuery = ({String filter, Sport? sport, String? id});

final challengesProvider = FutureProvider.autoDispose.family<List<Challenge>, ChallengeQuery>((ref, q) async {
  ref.watch(activityRevision);
  final rows = await ref.watch(supabaseProvider).rows('list_challenges', {
    'p_filter': q.filter,
    'p_sport': q.sport?.name,
    'p_id': q.id,
  });
  return [for (final r in rows) Challenge.fromJson(r)];
});

class ChallengesScreen extends ConsumerStatefulWidget {
  const ChallengesScreen({super.key});
  @override
  ConsumerState<ChallengesScreen> createState() => _ChallengesState();
}

class _ChallengesState extends ConsumerState<ChallengesScreen> {
  String _filter = 'active';
  Sport? _sport;

  @override
  Widget build(BuildContext context) {
    final q = (filter: _filter, sport: _sport, id: null);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Challenges'),
        actions: [
          IconButton(
            tooltip: 'Leaderboards',
            onPressed: () => context.push('/leaderboards'),
            icon: const Icon(Icons.leaderboard_outlined),
          ),
          IconButton(
            tooltip: 'Create a challenge',
            onPressed: () => context.push('/challenges/new'),
            icon: const Icon(Icons.add_rounded),
          ),
        ],
      ),
      body: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Row(
              children: [
                for (final (k, l) in const [('active', 'Open'), ('joined', 'Joined'), ('past', 'Finished')])
                  Padding(
                    padding: const EdgeInsets.only(right: 8),
                    child: ChoiceChip(
                      label: Text(l),
                      selected: _filter == k,
                      onSelected: (_) => setState(() => _filter = k),
                    ),
                  ),
              ],
            ),
          ),
          SportFilter(value: _sport, onChanged: (s) => setState(() => _sport = s)),
          Expanded(
            child: AsyncView(
              ref.watch(challengesProvider(q)),
              onRetry: () => ref.invalidate(challengesProvider(q)),
              loading: const SkeletonList(itemHeight: 130),
              builder: (list) => list.isEmpty
                  ? const Notice(
                      icon: Icons.emoji_events_outlined,
                      title: 'No challenges here',
                      body: 'Try another filter, or create your own.',
                    )
                  : RefreshIndicator(
                      onRefresh: () => ref.refresh(challengesProvider(q).future),
                      child: ListView.separated(
                        padding: const EdgeInsets.fromLTRB(16, 4, 16, 24),
                        itemCount: list.length,
                        separatorBuilder: (_, _) => const SizedBox(height: 12),
                        itemBuilder: (_, i) => ChallengeCard(list[i]),
                      ),
                    ),
            ),
          ),
        ],
      ),
    );
  }
}

class ChallengeCard extends ConsumerWidget {
  const ChallengeCard(this.c, {super.key});
  final Challenge c;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final u = ref.watch(unitsProvider);
    return Panel(
      onTap: () => context.push('/challenge/${c.id}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Icon(
                c.sport == null ? Icons.bolt_rounded : sportIcon(c.sport!),
                size: 20,
                color: c.sport == null ? context.colors.muted : context.colors.sport(c.sport!),
              ),
              const SizedBox(width: 8),
              Expanded(child: Text(c.title, style: context.text.titleLarge)),
              if (c.completed)
                Icon(Icons.check_circle_rounded, color: context.colors.voltInk, semanticLabel: 'Completed'),
            ],
          ),
          if (c.description.isNotEmpty) ...[
            const SizedBox(height: 4),
            Text(c.description, style: context.text.bodyMedium, maxLines: 2, overflow: TextOverflow.ellipsis),
          ],
          const SizedBox(height: 12),
          if (c.joined) ...[
            ProgressBar(c.progress / c.target, label: c.title),
            const SizedBox(height: 8),
            Text('${c.amount(c.progress, u)} of ${c.amount(c.target, u)}', style: context.text.titleSmall),
            const SizedBox(height: 2),
          ],
          Text(
            '${c.time()}, ${c.participants} ${c.participants == 1 ? 'athlete' : 'athletes'}',
            style: context.text.labelMedium,
          ),
        ],
      ),
    );
  }
}

class RankRow {
  RankRow.fromJson(Map<String, dynamic> j)
    : rank = j['rank'],
      userId = j['user_id'],
      name = j['display_name'],
      username = j['username'],
      avatarPath = j['avatar_path'],
      value = (j['value'] as num).toDouble();
  final int rank;
  final String userId, name, username;
  final String? avatarPath;
  final double value;
}

class RankTile extends ConsumerWidget {
  const RankTile(this.r, {super.key, required this.value});
  final RankRow r;
  final String value;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = r.userId == ref.watch(userIdProvider);
    return Material(
      color: me ? context.colors.raised : Colors.transparent,
      borderRadius: BorderRadius.circular(8),
      child: InkWell(
        borderRadius: BorderRadius.circular(8),
        onTap: () => context.push('/athlete/${r.userId}'),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 8, vertical: 10),
          child: Row(
            children: [
              SizedBox(
                width: 40,
                child: Text(
                  '${r.rank}',
                  style: display(24, color: r.rank <= 3 ? context.colors.voltInk : context.colors.muted),
                  semanticsLabel: 'Rank ${r.rank}',
                ),
              ),
              Avatar(name: r.name, path: r.avatarPath, size: 36),
              const SizedBox(width: 12),
              Expanded(
                child: Text(
                  me ? '${r.name} (you)' : r.name,
                  style: context.text.titleSmall,
                  maxLines: 1,
                  overflow: TextOverflow.ellipsis,
                ),
              ),
              Text(value, style: display(20, color: context.colors.ink)),
            ],
          ),
        ),
      ),
    );
  }
}

class ChallengeScreen extends ConsumerStatefulWidget {
  const ChallengeScreen({super.key, required this.id});
  final String id;
  @override
  ConsumerState<ChallengeScreen> createState() => _ChallengeState();
}

class _ChallengeState extends ConsumerState<ChallengeScreen> {
  final _ranks = GlobalKey<PagedListState<RankRow>>();
  late final _q = (filter: 'active', sport: null, id: widget.id);

  Future<void> _reload() async {
    ref.invalidate(challengesProvider);
    await _ranks.currentState?.refresh();
  }

  @override
  Widget build(BuildContext context) {
    final db = ref.watch(supabaseProvider),
        u = ref.watch(unitsProvider),
        me = ref.watch(userIdProvider),
        value = ref.watch(challengesProvider(_q));
    final c = value.value?.firstOrNull;
    return Scaffold(
      appBar: AppBar(
        title: const Text('Challenge'),
        actions: [
          if (c != null && c.creatorId == me)
            IconButton(
              tooltip: 'Delete challenge',
              icon: const Icon(Icons.delete_outline_rounded),
              onPressed: () => attempt(context, () async {
                if (!await confirm(
                  context,
                  title: 'Delete this challenge?',
                  body: 'Everyone in it loses their ranking.',
                  action: 'Delete',
                )) {
                  return;
                }
                await db.from('challenges').delete().eq('id', c.id);
                ref.invalidate(challengesProvider);
                if (context.mounted) context.pop();
              }),
            ),
        ],
      ),
      body: AsyncView(
        value,
        onRetry: () => ref.invalidate(challengesProvider(_q)),
        builder: (list) {
          if (list.isEmpty) {
            return const Notice(
              icon: Icons.emoji_events_outlined,
              title: 'Challenge not available',
              body: 'It may have been deleted.',
            );
          }
          final c = list.first, open = c.endsAt.isAfter(DateTime.now());
          return PagedList<RankRow>(
            key: _ranks,
            pageSize: 50,
            gap: 0,
            load: (l) async => [
              for (final r in await db.rows('challenge_rankings', {
                'p_challenge': c.id,
                'p_limit': 50,
                'p_offset': l.length,
              }))
                RankRow.fromJson(r),
            ],
            itemBuilder: (_, r) => RankTile(r, value: c.amount(r.value, u)),
            empty: const Notice(icon: Icons.group_outlined, title: 'Nobody has joined yet', body: 'Be the first.'),
            header: Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(c.title, style: context.text.displaySmall),
                  const SizedBox(height: 6),
                  if (c.description.isNotEmpty) Text(c.description, style: context.text.bodyLarge),
                  const SizedBox(height: 4),
                  Text(
                    '${c.sport?.label ?? 'Any sport'}, ${DateFormat('d MMM').format(c.startsAt.toLocal())} to ${DateFormat('d MMM y').format(c.endsAt.toLocal())}. ${c.time()}.',
                    style: context.text.labelMedium,
                  ),
                  const SizedBox(height: 20),
                  if (c.joined) ...[
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        CountUp(
                          c.progress,
                          format: (v) => c.amount(v, u),
                          style: display(48, color: context.colors.ink),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(left: 8, bottom: 6),
                          child: Text(
                            'of ${c.amount(c.target, u)}',
                            style: context.text.bodyLarge!.copyWith(color: context.colors.muted),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 10),
                    ProgressBar(c.progress / c.target, label: 'Your progress'),
                    if (c.completed)
                      Padding(
                        padding: const EdgeInsets.only(top: 10),
                        child: Text('Completed. Well done.', style: context.text.titleSmall),
                      ),
                    const SizedBox(height: 8),
                    Text(
                      'Counts activities that everyone or your followers can see and that have a valid GPS track.',
                      style: context.text.bodySmall,
                    ),
                    if (open)
                      TextButton(
                        style: TextButton.styleFrom(foregroundColor: context.colors.danger, padding: EdgeInsets.zero),
                        onPressed: () => attempt(context, () async {
                          if (!await confirm(
                            context,
                            title: 'Leave this challenge?',
                            body: 'You will be removed from the rankings. You can join again.',
                            action: 'Leave',
                          )) {
                            return;
                          }
                          await db.from('challenge_participants').delete().eq('challenge_id', c.id).eq('user_id', me!);
                          await _reload();
                        }),
                        child: const Text('Leave challenge'),
                      ),
                  ] else if (open)
                    ActionButton(
                      'Join challenge',
                      onPressed: () async {
                        await db.from('challenge_participants').insert({'challenge_id': c.id});
                        await _reload();
                      },
                    ),
                  SectionTitle('Rankings, ${c.participants} ${c.participants == 1 ? 'athlete' : 'athletes'}'),
                ],
              ),
            ),
          );
        },
      ),
    );
  }
}

class NewChallengeScreen extends ConsumerStatefulWidget {
  const NewChallengeScreen({super.key});
  @override
  ConsumerState<NewChallengeScreen> createState() => _NewChallengeState();
}

class _NewChallengeState extends ConsumerState<NewChallengeScreen> {
  final _form = GlobalKey<FormState>(),
      _title = TextEditingController(),
      _description = TextEditingController(),
      _target = TextEditingController();
  bool _distance = true;
  Sport? _sport;
  DateTimeRange _dates = DateTimeRange(
    start: DateUtils.dateOnly(DateTime.now()),
    end: DateUtils.dateOnly(DateTime.now().add(const Duration(days: 30))),
  );

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    _target.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final v = parseAmount(_target.text)!, db = ref.read(supabaseProvider), e = _dates.end;
    final row = await db
        .from('challenges')
        .insert({
          'creator_id': ref.read(userIdProvider),
          'title': _title.text.trim(),
          'description': _description.text.trim(),
          'metric': _distance ? 'distance' : 'count',
          'sport': _sport?.name,
          'target': _distance ? v * ref.read(unitsProvider).distanceUnit : v.roundToDouble(),
          'starts_at': _dates.start.toUtc().toIso8601String(),
          'ends_at': DateTime(e.year, e.month, e.day + 1).toUtc().toIso8601String(),
        })
        .select('id')
        .single();
    await db.from('challenge_participants').insert({'challenge_id': row['id']});
    ref.invalidate(challengesProvider);
    if (mounted) context.pushReplacement('/challenge/${row['id']}');
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('New challenge')),
    body: Form(
      key: _form,
      child: ListView(
        padding: const EdgeInsets.all(16),
        children: [
          TextFormField(
            controller: _title,
            maxLength: 80,
            validator: (v) => (v ?? '').trim().length < 3 ? 'Use at least 3 characters' : null,
            decoration: const InputDecoration(labelText: 'Name'),
          ),
          TextFormField(
            controller: _description,
            maxLength: 500,
            minLines: 2,
            maxLines: 4,
            decoration: const InputDecoration(labelText: 'Description (optional)', alignLabelWithHint: true),
          ),
          const SizedBox(height: 8),
          Wrap(
            spacing: 8,
            children: [
              ChoiceChip(
                label: const Text('Total distance'),
                selected: _distance,
                onSelected: (_) => setState(() => _distance = true),
              ),
              ChoiceChip(
                label: const Text('Number of activities'),
                selected: !_distance,
                onSelected: (_) => setState(() => _distance = false),
              ),
            ],
          ),
          SportFilter(
            value: _sport,
            onChanged: (s) => setState(() => _sport = s),
            padding: const EdgeInsets.symmetric(vertical: 12),
          ),
          TextFormField(
            controller: _target,
            keyboardType: const TextInputType.numberWithOptions(decimal: true),
            validator: (v) {
              final n = parseAmount(v);
              return n == null || n > 6000 || (!_distance && n < 1) ? 'Enter a number up to 6,000' : null;
            },
            decoration: InputDecoration(
              labelText: 'Target',
              suffixText: _distance ? ref.watch(unitsProvider).distanceLabel : 'activities',
            ),
          ),
          const SizedBox(height: 16),
          OutlinedButton.icon(
            icon: const Icon(Icons.date_range_rounded),
            label: Text('${DateFormat('d MMM y').format(_dates.start)} to ${DateFormat('d MMM y').format(_dates.end)}'),
            onPressed: () async {
              final today = DateUtils.dateOnly(DateTime.now());
              final r = await showDateRangePicker(
                context: context,
                firstDate: today,
                lastDate: today.add(const Duration(days: 364)),
                initialDateRange: _dates,
              );
              if (r != null) setState(() => _dates = r);
            },
          ),
          const SizedBox(height: 24),
          Text('Anyone on Paceon can find and join this challenge.', style: context.text.bodySmall),
          const SizedBox(height: 8),
          ActionButton('Create challenge', onPressed: _save),
        ],
      ),
    ),
  );
}
