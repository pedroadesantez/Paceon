import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/avatar.dart';
import '../../core/widgets/ui.dart';
import '../activities/activity.dart';
import '../activities/activity_card.dart';
import '../activities/activity_repository.dart';
import '../social/athlete_tile.dart';
import '../social/report_sheet.dart';
import '../social/social_repository.dart';

/// Your own profile when [id] is null.
class ProfileScreen extends ConsumerWidget {
  const ProfileScreen({super.key, this.id});
  final String? id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(userIdProvider), uid = id ?? me ?? '', mine = uid == me;
    final profile = ref.watch(profileProvider(uid));
    // Offline, your own profile still opens from the saved copy.
    final saved = mine ? ref.watch(meProvider).value : null;
    final p = profile.value ?? (profile.hasError && saved != null ? Profile.fromJson(saved.profile) : null);

    return Scaffold(
      appBar: AppBar(
        title: Text(p == null ? 'Profile' : '@${p.username}'),
        actions: [
          if (mine) ...[
            IconButton(
              tooltip: 'Leaderboards',
              onPressed: () => context.push('/leaderboards'),
              icon: const Icon(Icons.leaderboard_outlined),
            ),
            IconButton(
              tooltip: 'Settings',
              onPressed: () => context.push('/settings'),
              icon: const Icon(Icons.settings_outlined),
            ),
          ] else if (p != null)
            PopupMenuButton<VoidCallback>(
              onSelected: (f) => f(),
              itemBuilder: (_) => [
                PopupMenuItem(
                  value: () => showReportSheet(context, type: 'profile', id: uid),
                  child: const Text('Report'),
                ),
                PopupMenuItem(value: () => _block(context, ref, p), child: const Text('Block')),
              ],
            ),
        ],
      ),
      body: p == null
          ? (profile.hasError
                ? ErrorNotice(profile.error!, onRetry: () => ref.invalidate(profileProvider(uid)))
                : profile.isLoading
                ? const SkeletonList(itemHeight: 120)
                : const Notice(
                    icon: Icons.person_off_outlined,
                    title: 'Athlete not available',
                    body: 'This account does not exist or cannot be shown to you.',
                  ))
          : PagedList<Activity>(
              key: ValueKey((uid, p.canView, ref.watch(activityRevision))),
              header: _Header(p, mine: mine, onChanged: () => ref.invalidate(profileProvider(uid))),
              pageSize: ActivityRepository.pageSize,
              skeletonHeight: 220,
              load: (l) => p.canView ? ref.read(activityRepository).ofAthlete(uid, l) : Future.value(const []),
              itemBuilder: (_, a) => ActivityCard(a, showAthlete: false),
              empty: p.canView
                  ? Notice(
                      icon: Icons.route_rounded,
                      title: 'No activities yet',
                      body: mine
                          ? 'Your saved activities appear here.'
                          : '${p.name} has not shared an activity with you.',
                      action: mine ? 'Record one' : null,
                      onAction: () => context.push('/record'),
                    )
                  : Notice(
                      icon: Icons.lock_outline_rounded,
                      title: 'This account is private',
                      body: 'Follow ${p.name} to see their activities.',
                    ),
            ),
    );
  }

  Future<void> _block(BuildContext context, WidgetRef ref, Profile p) async {
    final yes = await confirm(
      context,
      title: 'Block ${p.name}?',
      body: 'You will not see each other anywhere in Paceon, and any follows between you end. We will not tell them.',
      action: 'Block',
    );
    if (!yes || !context.mounted) return;
    if (await attempt(context, () => ref.read(socialRepository).block(p.id), success: 'Blocked') && context.mounted) {
      ref.read(activityRevision.notifier).bump();
      context.go('/home');
    }
  }
}

class _Header extends ConsumerWidget {
  const _Header(this.p, {required this.mine, required this.onChanged});
  final Profile p;
  final bool mine;
  final VoidCallback onChanged;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final units = ref.watch(unitsProvider), muted = context.text.bodyMedium!.copyWith(color: context.colors.muted);
    Widget count(int n, String label, String kind) => InkWell(
      onTap: p.canView ? () => context.push('/athlete/${p.id}/$kind') : null,
      child: Padding(
        padding: const EdgeInsets.symmetric(vertical: 12),
        child: Text.rich(
          TextSpan(
            text: '$n ',
            style: context.text.titleSmall,
            children: [TextSpan(text: label, style: context.text.labelMedium)],
          ),
        ),
      ),
    );
    return Padding(
      padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Row(
            children: [
              Avatar(name: p.name, path: p.avatarPath, size: 76),
              const SizedBox(width: 16),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(p.name, style: context.text.headlineSmall),
                    if (p.location.isNotEmpty) Text(p.location, style: muted),
                    if (!mine && p.followsMe) Text('Follows you', style: context.text.labelMedium),
                    Wrap(
                      spacing: 16,
                      children: [
                        count(p.followers, p.followers == 1 ? 'follower' : 'followers', 'followers'),
                        count(p.following, 'following', 'following'),
                      ],
                    ),
                  ],
                ),
              ),
            ],
          ),
          if (p.bio.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 8),
              child: Text(p.bio, style: context.text.bodyLarge),
            ),
          if (p.goal.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 6),
              child: Text('Working towards: ${p.goal}', style: muted),
            ),
          if (p.sports.isNotEmpty)
            Padding(
              padding: const EdgeInsets.only(top: 10),
              child: Wrap(
                spacing: 14,
                children: [
                  for (final s in p.sports)
                    Row(
                      mainAxisSize: MainAxisSize.min,
                      children: [
                        Icon(sportIcon(s), size: 18, color: context.colors.sport(s)),
                        const SizedBox(width: 4),
                        Text(s.label, style: context.text.labelMedium),
                      ],
                    ),
                ],
              ),
            ),
          const SizedBox(height: 16),
          if (!mine)
            Row(
              children: [
                Expanded(
                  child: FollowButton(
                    id: p.id,
                    following: p.isFollowing,
                    requested: p.requested,
                    expand: true,
                    onChanged: onChanged,
                  ),
                ),
                if (p.followsMe) ...[
                  const SizedBox(width: 8),
                  Expanded(
                    child: OutlinedButton(
                      onPressed: () => context.push('/messages/${p.id}'),
                      child: const Text('Message'),
                    ),
                  ),
                ],
              ],
            )
          else
            Row(
              children: [
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => context.push('/settings/profile'),
                    child: const Text('Edit profile'),
                  ),
                ),
                const SizedBox(width: 8),
                Expanded(
                  child: OutlinedButton(
                    onPressed: () => context.push('/history'),
                    child: const Text('Activity history'),
                  ),
                ),
              ],
            ),
          if (p.canView) ...[
            const SizedBox(height: 20),
            Row(
              children: [
                Expanded(child: Stat('Activities', '${p.activities}', size: 30)),
                Expanded(
                  child: Stat('Distance', units.distance(p.distanceM, digits: 0), unit: units.distanceLabel, size: 30),
                ),
                Expanded(child: Stat('Active time', formatLongDuration(p.durationS), size: 30)),
              ],
            ),
          ],
          const SectionTitle('Activities'),
        ],
      ),
    );
  }
}
