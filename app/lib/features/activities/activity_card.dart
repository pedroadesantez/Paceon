import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:flutter/services.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';

import '../../core/errors.dart';
import '../../core/format.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/avatar.dart';
import '../../core/widgets/route_view.dart';
import '../../core/widgets/ui.dart';
import 'activity.dart';
import 'activity_repository.dart';

/// Kudos with an immediate response. Rolls back if the server says no.
class KudosButton extends ConsumerStatefulWidget {
  const KudosButton(this.activity, {super.key});
  final Activity activity;
  @override
  ConsumerState<KudosButton> createState() => _KudosState();
}

class _KudosState extends ConsumerState<KudosButton> with SingleTickerProviderStateMixin {
  late bool _given = widget.activity.gaveKudos;
  late int _count = widget.activity.kudos;
  bool _busy = false;
  late final _pop = AnimationController(vsync: this, duration: const Duration(milliseconds: 260), value: 1);

  @override
  void didUpdateWidget(KudosButton old) {
    super.didUpdateWidget(old);
    if (!identical(old.activity, widget.activity)) {
      _given = widget.activity.gaveKudos;
      _count = widget.activity.kudos;
    }
  }

  @override
  void dispose() {
    _pop.dispose();
    super.dispose();
  }

  void _flip() => setState(() {
    _given = !_given;
    _count += _given ? 1 : -1;
  });

  Future<void> _toggle() async {
    if (_busy) return;
    _busy = true;
    _flip();
    if (_given) {
      unawaited(HapticFeedback.lightImpact());
      if (!MediaQuery.disableAnimationsOf(context)) unawaited(_pop.forward(from: 0));
    }
    try {
      await ref.read(activityRepository).setKudos(widget.activity.id, _given);
    } catch (e) {
      if (mounted) {
        _flip();
        showMessage(context, describeError(e));
      }
    } finally {
      _busy = false;
    }
  }

  @override
  Widget build(BuildContext context) {
    final mine = widget.activity.userId == ref.watch(userIdProvider), c = context.colors;
    void press() => mine ? context.push('/activity/${widget.activity.id}/kudos') : _toggle();
    return Semantics(
      container: true,
      button: true,
      onTap: press,
      selected: _given,
      label: mine ? '$_count kudos, see who' : (_given ? 'Remove kudos, $_count so far' : 'Give kudos, $_count so far'),
      excludeSemantics: true,
      child: TextButton.icon(
        onPressed: press,
        style: TextButton.styleFrom(foregroundColor: _given ? c.voltInk : c.muted),
        icon: ScaleTransition(
          scale: Tween(begin: .6, end: 1.0).animate(CurvedAnimation(parent: _pop, curve: Curves.easeOutBack)),
          child: Icon(_given ? Icons.back_hand_rounded : Icons.back_hand_outlined, size: 20),
        ),
        label: Text('$_count'),
      ),
    );
  }
}

/// Said in place of the route of your own activity when nothing could be drawn.
const noRouteText = 'No route: GPS was not ready, or you did not move far enough.';

class ActivityCard extends ConsumerWidget {
  const ActivityCard(this.a, {super.key, this.showAthlete = true});
  final Activity a;
  final bool showAthlete;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final units = ref.watch(unitsProvider), effort = units.effort(a.sport, a.avgSpeed), c = context.colors;
    // You see your whole route. Others get the one with start and end hidden, which can leave
    // nothing of a short activity.
    final mine = a.userId == ref.watch(userIdProvider);
    final exact = mine ? ref.watch(exactRouteProvider(a.id)).value : null;
    final lines = exact ?? a.polylines;
    return Panel(
      padding: EdgeInsets.zero,
      onTap: () => context.push('/activity/${a.id}'),
      child: Column(
        crossAxisAlignment: CrossAxisAlignment.start,
        children: [
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 14, 16, 0),
            child: Row(
              children: [
                if (showAthlete) ...[
                  GestureDetector(
                    onTap: () => context.push('/athlete/${a.userId}'),
                    child: Avatar(name: a.displayName, path: a.avatarPath),
                  ),
                  const SizedBox(width: 12),
                ],
                Expanded(
                  child: Column(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      if (showAthlete)
                        Text(
                          a.displayName,
                          style: context.text.titleSmall,
                          maxLines: 1,
                          overflow: TextOverflow.ellipsis,
                        ),
                      Row(
                        children: [
                          Icon(sportIcon(a.sport), size: 16, color: c.sport(a.sport), semanticLabel: a.sport.label),
                          const SizedBox(width: 6),
                          Flexible(
                            child: Text(
                              formatWhen(a.startedAt),
                              style: context.text.labelMedium,
                              overflow: TextOverflow.ellipsis,
                            ),
                          ),
                          if (a.visibility == ActivityVisibility.private) ...[
                            const SizedBox(width: 6),
                            Icon(Icons.lock_outline_rounded, size: 14, color: c.muted, semanticLabel: 'Only you'),
                          ],
                        ],
                      ),
                    ],
                  ),
                ),
              ],
            ),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 10, 16, 12),
            child: Text(a.title, style: context.text.titleLarge, maxLines: 2, overflow: TextOverflow.ellipsis),
          ),
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 0, 16, 14),
            child: Row(
              children: [
                Expanded(child: Stat('Distance', units.distance(a.distanceM), unit: units.distanceLabel)),
                Expanded(child: Stat('Time', formatDuration(a.durationS))),
                Expanded(child: Stat(effort.label, effort.value, unit: effort.unit)),
              ],
            ),
          ),
          if (lines.isNotEmpty)
            RoutePreview(polylines: lines, color: c.sport(a.sport))
          else if (exact != null)
            RoutePreview(polylines: const [], color: c.sport(a.sport), height: 72, empty: noRouteText),
          Row(
            children: [
              const SizedBox(width: 4),
              KudosButton(a),
              TextButton.icon(
                onPressed: () => context.push('/activity/${a.id}?comment=1'),
                style: TextButton.styleFrom(foregroundColor: c.muted),
                icon: const Icon(Icons.chat_bubble_outline_rounded, size: 20, semanticLabel: 'Comments'),
                label: Text('${a.comments}'),
              ),
              // The photos themselves are inside the activity.
              if (a.photos.isNotEmpty)
                TextButton.icon(
                  onPressed: () => context.push('/activity/${a.id}'),
                  style: TextButton.styleFrom(foregroundColor: c.muted),
                  icon: const Icon(Icons.photo_camera_outlined, size: 20, semanticLabel: 'Photos'),
                  label: Text('${a.photos.length}'),
                ),
            ],
          ),
        ],
      ),
    );
  }
}

final photoUrlsProvider = FutureProvider.autoDispose.family<Map<String, String>, String>(
  (ref, joined) => ref.watch(activityRepository).photoUrls(joined.split('\n')),
);

class PhotoStrip extends ConsumerWidget {
  const PhotoStrip({super.key, required this.paths, required this.height, this.onLongPress});
  final List<String> paths;
  final double height;
  final ValueChanged<String>? onLongPress;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final urls = ref.watch(photoUrlsProvider(paths.join('\n')));
    return SizedBox(
      height: height,
      child: switch (urls) {
        AsyncData(:final value) => ListView.separated(
          scrollDirection: Axis.horizontal,
          itemCount: paths.length,
          separatorBuilder: (_, _) => const SizedBox(width: 2),
          itemBuilder: (context, i) {
            final url = value[paths[i]];
            final broken = Container(
              width: height,
              color: context.colors.raised,
              child: const Icon(Icons.broken_image_outlined),
            );
            if (url == null) return broken;
            return GestureDetector(
              onTap: () => showPhoto(context, NetworkImage(url), 'Activity photo ${i + 1}'),
              onLongPress: onLongPress == null ? null : () => onLongPress!(paths[i]),
              child: Image.network(
                url,
                height: height,
                width: paths.length == 1 ? MediaQuery.sizeOf(context).width - 32 : height * 1.25,
                fit: BoxFit.cover,
                cacheHeight: (height * MediaQuery.devicePixelRatioOf(context)).round(),
                semanticLabel: 'Activity photo ${i + 1} of ${paths.length}',
                errorBuilder: (_, _, _) => broken,
              ),
            );
          },
        ),
        AsyncError() => Center(child: Text('Photos could not be loaded', style: context.text.labelMedium)),
        _ => Skeleton(height: height, radius: 0),
      },
    );
  }
}
