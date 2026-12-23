import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/db.dart';
import '../../core/providers.dart';
import '../../core/sport.dart';
import '../../core/theme.dart';
import '../../core/widgets/ui.dart';
import 'challenge_screens.dart';

class LeaderboardScreen extends ConsumerStatefulWidget {
  const LeaderboardScreen({super.key});
  @override
  ConsumerState<LeaderboardScreen> createState() => _LeaderboardState();
}

class _LeaderboardState extends ConsumerState<LeaderboardScreen> {
  String _scope = 'friends', _metric = 'distance', _range = 'This week';
  Sport? _sport;
  DateTimeRange? _custom;

  (DateTime, DateTime) get _dates {
    final n = DateTime.now(), tomorrow = DateTime(n.year, n.month, n.day + 1);
    return switch (_range) {
      'This week' => (DateTime(n.year, n.month, n.day - n.weekday + 1), tomorrow),
      'This month' => (DateTime(n.year, n.month), tomorrow),
      'This year' => (DateTime(n.year), tomorrow),
      'All time' => (DateTime(2015), tomorrow),
      _ => (_custom!.start, DateTime(_custom!.end.year, _custom!.end.month, _custom!.end.day + 1)),
    };
  }

  Future<void> _setRange(String v) async {
    if (v == 'Choose dates') {
      final r = await showDateRangePicker(
        context: context,
        firstDate: DateTime(2015),
        lastDate: DateTime.now(),
        initialDateRange: _custom,
      );
      if (r == null) return;
      _custom = r;
      v = '${DateFormat('d MMM').format(r.start)} to ${DateFormat('d MMM').format(r.end)}';
    }
    setState(() => _range = v);
  }

  @override
  Widget build(BuildContext context) {
    final u = ref.watch(unitsProvider), db = ref.watch(supabaseProvider);
    final (from, to) = _dates;
    Widget chip(String label, bool on, VoidCallback tap) => Padding(
      padding: const EdgeInsets.only(right: 8),
      child: ChoiceChip(label: Text(label), selected: on, onSelected: (_) => tap()),
    );
    return Scaffold(
      appBar: AppBar(
        title: const Text('Leaderboards'),
        actions: [
          PopupMenuButton<String>(
            tooltip: 'Choose a period',
            onSelected: _setRange,
            itemBuilder: (_) => [
              for (final r in ['This week', 'This month', 'This year', 'All time', 'Choose dates'])
                PopupMenuItem(value: r, child: Text(r)),
            ],
            child: Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16, vertical: 12),
              child: Row(
                children: [
                  Text(_range, style: context.text.titleSmall),
                  const Icon(Icons.arrow_drop_down_rounded),
                ],
              ),
            ),
          ),
        ],
      ),
      body: Column(
        children: [
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
            child: Row(
              children: [
                chip('Following', _scope == 'friends', () => setState(() => _scope = 'friends')),
                chip('Everyone', _scope == 'global', () => setState(() => _scope = 'global')),
                const SizedBox(width: 8),
                chip('Distance', _metric == 'distance', () => setState(() => _metric = 'distance')),
                chip('Activities', _metric == 'activities', () => setState(() => _metric = 'activities')),
              ],
            ),
          ),
          SportFilter(value: _sport, onChanged: (s) => setState(() => _sport = s)),
          Expanded(
            child: PagedList<RankRow>(
              key: ValueKey((_scope, _metric, _range, _sport)),
              pageSize: 50,
              gap: 0,
              load: (l) async => [
                for (final r in await db.rows('leaderboard', {
                  'p_scope': _scope,
                  'p_metric': _metric,
                  'p_from': from.toUtc().toIso8601String(),
                  'p_to': to.toUtc().toIso8601String(),
                  'p_sport': _sport?.name, 'p_limit': 50, 'p_offset': l.length, //
                }))
                  RankRow.fromJson(r),
              ],
              itemBuilder: (_, r) => RankTile(
                r,
                value: _metric == 'distance' ? u.distanceWithUnit(r.value, digits: 1) : '${r.value.toInt()}',
              ),
              empty: Notice(
                icon: Icons.leaderboard_outlined,
                title: 'No one is ranked yet',
                body: _scope == 'friends'
                    ? 'You and the athletes you follow appear here after recording.'
                    : 'Only activities visible to everyone, from public accounts, count here.',
              ),
            ),
          ),
        ],
      ),
    );
  }
}
