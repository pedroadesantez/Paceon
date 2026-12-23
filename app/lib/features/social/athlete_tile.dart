import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/avatar.dart';
import '../../core/widgets/ui.dart';
import 'social_repository.dart';

class FollowButton extends ConsumerStatefulWidget {
  const FollowButton({
    super.key,
    required this.id,
    required this.following,
    this.requested = false,
    this.onChanged,
    this.expand = false,
  });
  final String id;
  final bool following, requested, expand;
  final VoidCallback? onChanged;
  @override
  ConsumerState<FollowButton> createState() => _FollowState();
}

class _FollowState extends ConsumerState<FollowButton> {
  late String _state = widget.following ? 'following' : (widget.requested ? 'requested' : '');

  @override
  void didUpdateWidget(FollowButton old) {
    super.didUpdateWidget(old);
    if (old.following != widget.following || old.requested != widget.requested) {
      _state = widget.following ? 'following' : (widget.requested ? 'requested' : '');
    }
  }

  @override
  Widget build(BuildContext context) {
    if (widget.id == ref.watch(userIdProvider)) return const SizedBox.shrink();
    return ActionButton(
      switch (_state) {
        'following' => 'Following',
        'requested' => 'Requested',
        _ => 'Follow',
      },
      expand: widget.expand,
      outlined: _state.isNotEmpty,
      onPressed: () async {
        final repo = ref.read(socialRepository);
        if (_state.isEmpty) {
          final s = await repo.follow(widget.id);
          if (mounted) setState(() => _state = s);
        } else {
          if (_state == 'following' &&
              !await confirm(
                context,
                title: 'Unfollow this athlete?',
                body: 'Their activities will leave your feed.',
                action: 'Unfollow',
              )) {
            return;
          }
          await repo.unfollow(widget.id);
          if (mounted) setState(() => _state = '');
        }
        widget.onChanged?.call();
      },
    );
  }
}

class AthleteTile extends StatelessWidget {
  const AthleteTile(this.a, {super.key, this.trailing});
  final Athlete a;
  final Widget? trailing;

  @override
  Widget build(BuildContext context) => InkWell(
    onTap: () => context.push('/athlete/${a.id}'),
    child: Padding(
      padding: const EdgeInsets.symmetric(vertical: 6),
      child: Row(
        children: [
          Avatar(name: a.name, path: a.avatarPath, size: 44),
          const SizedBox(width: 12),
          Expanded(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                Text(a.name, style: context.text.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                Row(
                  children: [
                    Flexible(
                      child: Text(
                        '@${a.username}',
                        style: context.text.bodySmall,
                        maxLines: 1,
                        overflow: TextOverflow.ellipsis,
                      ),
                    ),
                    if (a.isPrivate)
                      Icon(
                        Icons.lock_outline_rounded,
                        size: 13,
                        color: context.colors.muted,
                        semanticLabel: ', private',
                      ),
                  ],
                ),
              ],
            ),
          ),
          const SizedBox(width: 8),
          trailing ?? FollowButton(id: a.id, following: a.isFollowing),
        ],
      ),
    ),
  );
}
