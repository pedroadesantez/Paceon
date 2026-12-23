import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/ui.dart';

const _icons = {
  'flag': Icons.flag_outlined,
  'repeat': Icons.repeat_rounded,
  'medal': Icons.military_tech_outlined,
  'route': Icons.route_rounded,
  'trophy': Icons.emoji_events_outlined,
  'globe': Icons.public_rounded,
  'calendar': Icons.calendar_month_outlined,
  'flame': Icons.local_fire_department_outlined,
  'mountain': Icons.terrain_rounded,
};

typedef _Achievement = ({String name, String description, String icon, DateTime? unlocked, String? activityId});

final achievementsProvider = FutureProvider.autoDispose<List<_Achievement>>((ref) async {
  ref.watch(activityRevision);
  final db = ref.watch(supabaseProvider);
  final (all, mine) = await (
    db.from('achievements').select().order('sort', ascending: true),
    db.from('user_achievements').select().eq('user_id', ref.watch(userIdProvider)!),
  ).wait;
  final got = {for (final m in mine) m['achievement_id']: m};
  return [
    for (final a in all)
      (
        name: a['name'] as String,
        description: a['description'] as String,
        icon: a['icon'] as String,
        unlocked: got[a['id']] == null ? null : DateTime.parse(got[a['id']]!['unlocked_at']),
        activityId: got[a['id']]?['activity_id'] as String?,
      ),
  ];
});

class AchievementsScreen extends ConsumerWidget {
  const AchievementsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(title: const Text('Achievements')),
    body: AsyncView(
      ref.watch(achievementsProvider),
      onRetry: () => ref.invalidate(achievementsProvider),
      builder: (list) {
        final done = list.where((a) => a.unlocked != null).length, c = context.colors;
        return ListView(
          padding: const EdgeInsets.all(16),
          children: [
            Text.rich(
              TextSpan(
                text: '$done',
                style: display(56, color: c.ink),
                children: [
                  TextSpan(
                    text: ' of ${list.length} unlocked',
                    style: display(24, color: c.muted, weight: FontWeight.w600),
                  ),
                ],
              ),
            ),
            const SizedBox(height: 12),
            for (final a in list)
              MergeSemantics(
                child: ListTile(
                  contentPadding: const EdgeInsets.symmetric(vertical: 4),
                  leading: Container(
                    width: 48,
                    height: 48,
                    decoration: BoxDecoration(
                      shape: BoxShape.circle,
                      color: a.unlocked == null ? c.raised : Palette.volt,
                    ),
                    child: Icon(
                      _icons[a.icon] ?? Icons.star_outline_rounded,
                      color: a.unlocked == null ? c.muted : Palette.onVolt,
                    ),
                  ),
                  title: Text(a.name),
                  subtitle: Text(
                    a.unlocked == null
                        ? a.description
                        : '${a.description}\nUnlocked ${DateFormat('d MMM y').format(a.unlocked!.toLocal())}',
                  ),
                  trailing: a.unlocked == null
                      ? Icon(Icons.lock_outline_rounded, size: 18, color: c.muted, semanticLabel: 'Locked')
                      : null,
                  onTap: a.activityId == null ? null : () => context.push('/activity/${a.activityId}'),
                ),
              ),
          ],
        );
      },
    ),
  );
}
