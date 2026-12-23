import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/providers.dart';
import '../../core/widgets/ui.dart';
import 'athlete_tile.dart';
import 'social_repository.dart';

class ConnectionsScreen extends ConsumerWidget {
  const ConnectionsScreen({super.key, required this.id, required this.kind});
  final String id, kind;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final followers = kind == 'followers', mine = id == ref.watch(userIdProvider), repo = ref.watch(socialRepository);
    final list = GlobalKey<PagedListState<Athlete>>();
    return Scaffold(
      appBar: AppBar(title: Text(followers ? 'Followers' : 'Following')),
      body: PagedList<Athlete>(
        key: list,
        pageSize: 50,
        gap: 4,
        load: (l) => repo.connections(id, kind, l.length),
        itemBuilder: (context, a) => AthleteTile(
          a,
          trailing: followers && mine
              ? ActionButton(
                  'Remove',
                  outlined: true,
                  expand: false,
                  onPressed: () async {
                    if (!await confirm(
                      context,
                      title: 'Remove ${a.name}?',
                      body: 'They will stop seeing your followers-only activities. We will not tell them.',
                      action: 'Remove',
                    )) {
                      return;
                    }
                    await repo.removeFollower(a.id);
                    await list.currentState?.refresh();
                  },
                )
              : null,
        ),
        empty: Notice(
          icon: Icons.people_outline_rounded,
          title: followers ? 'No followers yet' : 'Not following anyone yet',
          body: followers ? 'People who follow this athlete appear here.' : 'Search for athletes in Explore.',
        ),
      ),
    );
  }
}

class FollowRequestsScreen extends ConsumerWidget {
  const FollowRequestsScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Future<void> answer(Athlete a, bool yes) async {
      await ref.read(socialRepository).respond(a.id, yes);
      ref.invalidate(followRequestsProvider);
    }

    return Scaffold(
      appBar: AppBar(title: const Text('Follow requests')),
      body: AsyncView(
        ref.watch(followRequestsProvider),
        onRetry: () => ref.invalidate(followRequestsProvider),
        builder: (list) => list.isEmpty
            ? const Notice(
                icon: Icons.how_to_reg_outlined,
                title: 'No requests waiting',
                body: 'When your account is private, people ask before they can follow you.',
              )
            : ListView(
                padding: const EdgeInsets.all(16),
                children: [
                  for (final a in list)
                    AthleteTile(
                      a,
                      trailing: Row(
                        mainAxisSize: MainAxisSize.min,
                        children: [
                          ActionButton('Accept', expand: false, onPressed: () => answer(a, true)),
                          const SizedBox(width: 8),
                          ActionButton('Decline', expand: false, outlined: true, onPressed: () => answer(a, false)),
                        ],
                      ),
                    ),
                ],
              ),
      ),
    );
  }
}
