import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/brand.dart';
import '../../core/widgets/ui.dart';
import '../activities/activity.dart';
import '../activities/activity_card.dart';
import '../activities/activity_repository.dart';
import '../social/notifications_screen.dart';

class HomeScreen extends ConsumerStatefulWidget {
  const HomeScreen({super.key});
  @override
  ConsumerState<HomeScreen> createState() => _HomeState();
}

class _HomeState extends ConsumerState<HomeScreen> {
  final _list = GlobalKey<PagedListState<Activity>>();

  @override
  Widget build(BuildContext context) {
    ref.listen(activityRevision, (_, _) => _list.currentState?.refresh());
    final unread = ref.watch(unreadProvider).value ?? 0;
    return Scaffold(
      appBar: AppBar(
        title: const PaceonWordmark(size: 26),
        actions: [
          IconButton(
            tooltip: 'Challenges',
            onPressed: () => context.push('/challenges'),
            icon: const Icon(Icons.emoji_events_outlined),
          ),
          IconButton(
            tooltip: 'Messages',
            onPressed: () => context.push('/messages'),
            icon: const Icon(Icons.mail_outline_rounded),
          ),
          IconButton(
            tooltip: unread == 0 ? 'Notifications' : 'Notifications, $unread unread',
            onPressed: () => context.push('/notifications'),
            icon: Badge(
              isLabelVisible: unread > 0,
              backgroundColor: Palette.volt,
              textColor: Palette.onVolt,
              label: ExcludeSemantics(child: Text(unread > 99 ? '99+' : '$unread')),
              child: const Icon(Icons.notifications_none_rounded),
            ),
          ),
          const SizedBox(width: 4),
        ],
      ),
      body: PagedList<Activity>(
        key: _list,
        pageSize: ActivityRepository.pageSize,
        load: ref.watch(activityRepository).feed,
        skeletonHeight: 260,
        header: const SyncBanner(),
        itemBuilder: (_, a) => ActivityCard(a),
        empty: Notice(
          icon: Icons.directions_run_rounded,
          title: 'Your feed starts here',
          body: 'Record an activity, or follow athletes to see theirs.',
          action: 'Find athletes',
          onAction: () => context.go('/explore'),
        ),
      ),
    );
  }
}

/// Tells the athlete what is still only on this phone.
class SyncBanner extends ConsumerWidget {
  const SyncBanner({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final s = ref.watch(syncProvider);
    return AnimatedSize(
      duration: context.motion(200),
      child: s.pending == 0
          ? const SizedBox(width: double.infinity, height: 4)
          : Padding(
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 12),
              child: Panel(
                padding: const EdgeInsets.fromLTRB(16, 6, 6, 6),
                onTap: () => context.push('/history'),
                child: Row(
                  children: [
                    Icon(
                      s.running ? Icons.cloud_upload_outlined : Icons.cloud_off_rounded,
                      color: context.colors.muted,
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: Text(
                        s.running ? 'Uploading ${s.pending}' : '${s.pending} waiting to upload',
                        style: context.text.titleSmall,
                      ),
                    ),
                    TextButton(
                      onPressed: s.running ? null : ref.read(syncProvider.notifier).syncNow,
                      child: const Text('Upload now'),
                    ),
                  ],
                ),
              ),
            ),
    );
  }
}
