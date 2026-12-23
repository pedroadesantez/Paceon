import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/route_view.dart';
import '../../core/widgets/ui.dart';
import '../record/engine/geo.dart';
import '../record/engine/track.dart';
import '../record/gpx.dart';
import '../sync/local_store.dart';
import 'activity.dart';
import 'activity_repository.dart';
import 'activity_screen.dart';

class HistoryScreen extends ConsumerStatefulWidget {
  const HistoryScreen({super.key});
  @override
  ConsumerState<HistoryScreen> createState() => _HistoryState();
}

class _HistoryState extends ConsumerState<HistoryScreen> {
  HistoryFilter _f = (sport: null, from: null, to: null);
  String _period = 'All time';

  Future<void> _pick(String period) async {
    final now = DateTime.now(), today = DateTime(now.year, now.month, now.day);
    DateTime? from, to;
    switch (period) {
      case 'This week':
        from = DateTime(today.year, today.month, today.day - today.weekday + 1);
      case 'This month':
        from = DateTime(today.year, today.month);
      case 'This year':
        from = DateTime(today.year);
      case 'Choose dates':
        final r = await showDateRangePicker(context: context, firstDate: DateTime(2015), lastDate: today);
        if (r == null) return;
        from = r.start;
        to = DateTime(r.end.year, r.end.month, r.end.day + 1);
        period = '${DateFormat('d MMM y').format(r.start)} to ${DateFormat('d MMM y').format(r.end)}';
    }
    setState(() {
      _period = period;
      _f = (sport: _f.sport, from: from, to: to);
    });
  }

  @override
  Widget build(BuildContext context) {
    final u = ref.watch(unitsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Activity history')),
      body: Column(
        children: [
          SportFilter(value: _f.sport, onChanged: (s) => setState(() => _f = (sport: s, from: _f.from, to: _f.to))),
          Padding(
            padding: const EdgeInsets.symmetric(horizontal: 16),
            child: Align(
              alignment: Alignment.centerLeft,
              child: PopupMenuButton<String>(
                tooltip: 'Choose a period',
                onSelected: _pick,
                itemBuilder: (_) => [
                  for (final p in ['All time', 'This week', 'This month', 'This year', 'Choose dates'])
                    PopupMenuItem(value: p, child: Text(p)),
                ],
                child: Padding(
                  padding: const EdgeInsets.symmetric(vertical: 12),
                  child: Row(
                    mainAxisSize: MainAxisSize.min,
                    children: [
                      Text(_period, style: context.text.titleSmall),
                      const Icon(Icons.arrow_drop_down_rounded),
                    ],
                  ),
                ),
              ),
            ),
          ),
          Expanded(
            child: AsyncView(
              ref.watch(historyProvider),
              onRetry: () => ref.invalidate(historyProvider),
              builder: (h) {
                final list = filterHistory(h.saved, _f);
                if (list.isEmpty && h.waiting.isEmpty) {
                  return h.saved.isEmpty
                      ? Notice(
                          icon: Icons.route_rounded,
                          title: 'No activities yet',
                          body: 'Your first one will appear here, even without a connection.',
                          action: 'Record one',
                          onAction: () => context.push('/record'),
                        )
                      : const Notice(
                          icon: Icons.filter_alt_off_outlined,
                          title: 'Nothing matches',
                          body: 'Try another sport or a longer period.',
                        );
                }
                return RefreshIndicator(
                  onRefresh: () async {
                    await ref.read(syncProvider.notifier).syncNow();
                    ref.invalidate(historyProvider);
                  },
                  child: ListView.builder(
                    itemCount: h.waiting.length + list.length,
                    itemBuilder: (context, i) =>
                        i < h.waiting.length ? _waiting(h.waiting[i], u) : _saved(list, i - h.waiting.length, u),
                  ),
                );
              },
            ),
          ),
        ],
      ),
    );
  }

  Widget _waiting(LocalRecording r, Units u) => ListTile(
    leading: Icon(
      r.upload == UploadState.rejected ? Icons.error_outline_rounded : Icons.cloud_off_rounded,
      color: r.upload == UploadState.rejected ? context.colors.danger : null,
    ),
    title: Text(r.title, maxLines: 1, overflow: TextOverflow.ellipsis),
    subtitle: Text(
      r.upload == UploadState.rejected ? 'Could not be uploaded. Tap for details.' : 'On this phone, waiting to upload',
    ),
    trailing: Text(u.distanceWithUnit(r.distance), style: display(20, color: context.colors.ink)),
    onTap: () => context.push('/waiting/${r.id}'),
  );

  Widget _saved(List<Activity> list, int i, Units u) {
    final a = list[i], month = DateFormat('MMMM y').format(a.startedAt.toLocal());
    final first = i == 0 || DateFormat('MMMM y').format(list[i - 1].startedAt.toLocal()) != month;
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        if (first)
          Padding(
            padding: const EdgeInsets.fromLTRB(16, 20, 16, 4),
            child: Text(month, style: context.text.titleLarge),
          ),
        ListTile(
          leading: Icon(sportIcon(a.sport), color: context.colors.sport(a.sport), semanticLabel: a.sport.label),
          title: Text(a.title, maxLines: 1, overflow: TextOverflow.ellipsis),
          subtitle: Text('${formatWhen(a.startedAt)}, ${formatDuration(a.durationS)}'),
          trailing: Text(u.distanceWithUnit(a.distanceM), style: display(20, color: context.colors.ink)),
          onTap: () => context.push('/activity/${a.id}'),
        ),
      ],
    );
  }
}

typedef _Waiting = ({LocalRecording rec, List<TrackPoint> points, TrackSummary summary});

final _waitingProvider = FutureProvider.autoDispose.family<_Waiting?, String>((ref, id) async {
  ref.watch(activityRevision);
  final store = ref.watch(storeProvider), found = await store.recording(id);
  final r = found?.userId == ref.watch(userIdProvider) ? found : null;
  if (r == null) return null;
  final points = await store.points(id);
  return (rec: r, points: points, summary: TrackSummary.of(points));
});

/// A finished recording that is still only on this phone.
class WaitingScreen extends ConsumerWidget {
  const WaitingScreen({super.key, required this.id});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final u = ref.watch(unitsProvider);
    return Scaffold(
      appBar: AppBar(title: const Text('Waiting to upload')),
      body: AsyncView(
        ref.watch(_waitingProvider(id)),
        onRetry: () => ref.invalidate(_waitingProvider(id)),
        builder: (w) {
          if (w == null) {
            return Notice(
              icon: Icons.cloud_done_outlined,
              title: 'Uploaded',
              body: 'This activity is saved to your account.',
              action: 'Open it',
              onAction: () => context.pushReplacement('/activity/$id'),
            );
          }
          final (:rec, :points, :summary) = w;
          final speed = rec.activeMs < 1000 ? 0.0 : summary.distance / (rec.activeMs / 1000),
              e = u.effort(rec.sport, speed);
          final segments = <int, List<LatLngPoint>>{};
          for (final p in points) {
            segments.putIfAbsent(p.segment, () => []).add((lat: p.lat, lng: p.lng));
          }
          final rejected = rec.upload == UploadState.rejected;
          return ListView(
            padding: const EdgeInsets.all(16),
            children: [
              ClipRRect(
                borderRadius: BorderRadius.circular(14),
                child: RoutePreview(
                  height: 220,
                  color: context.colors.sport(rec.sport),
                  polylines: [
                    for (final s in segments.values)
                      if (s.length > 1) encodePolyline(s),
                  ],
                ),
              ),
              const SizedBox(height: 16),
              Text(rec.title, style: context.text.headlineMedium),
              Text(formatWhen(DateTime.fromMillisecondsSinceEpoch(rec.startedMs)), style: context.text.labelMedium),
              const SizedBox(height: 16),
              Row(
                children: [
                  Expanded(child: Stat('Distance', u.distance(summary.distance), unit: u.distanceLabel)),
                  Expanded(child: Stat('Time', formatDuration(rec.activeMs / 1000))),
                  Expanded(child: Stat(e.label, e.value, unit: e.unit)),
                ],
              ),
              const SizedBox(height: 20),
              Text(
                rejected
                    ? 'The server did not accept this activity: ${rec.lastError}. It is safe on this phone, and you can export it.'
                    : 'Saved on this phone. It uploads by itself when you are online.',
                style: context.text.bodyLarge,
              ),
              const SizedBox(height: 20),
              ActionButton(
                'Upload now',
                onPressed: () async {
                  await ref.read(syncProvider.notifier).syncNow();
                  ref.invalidate(_waitingProvider(id));
                },
              ),
              const SizedBox(height: 8),
              ActionButton(
                'Export GPX',
                outlined: true,
                onPressed: () => shareFile(
                  'paceon-${rec.id.substring(0, 8)}.gpx',
                  toGpx(title: rec.title, points: points),
                  'application/gpx+xml',
                ),
              ),
              const SizedBox(height: 8),
              ActionButton(
                'Delete from this phone',
                danger: true,
                onPressed: () async {
                  if (!await confirm(
                    context,
                    title: 'Delete this activity?',
                    body: 'It has not been uploaded, so this is the only copy.',
                    action: 'Delete',
                  )) {
                    return;
                  }
                  await ref.read(storeProvider).deleteRecording(id);
                  ref.read(activityRevision.notifier).bump();
                  await ref.read(syncProvider.notifier).sync();
                  if (context.mounted) context.pop();
                },
              ),
            ],
          );
        },
      ),
    );
  }
}
