import 'dart:async';
import 'dart:io';
import 'dart:math' as math;

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';
import 'package:path/path.dart' as p;
import 'package:path_provider/path_provider.dart';
import 'package:share_plus/share_plus.dart';

import '../../core/format.dart';
import '../../core/providers.dart';
import '../../core/theme.dart';
import '../../core/widgets/avatar.dart';
import '../../core/widgets/charts.dart';
import '../../core/widgets/route_view.dart';
import '../../core/widgets/ui.dart';
import '../flyover/flyover_path.dart';
import '../flyover/flyover_screen.dart';
import '../record/engine/geo.dart';
import '../record/gpx.dart';
import '../record/save_screen.dart';
import '../routes/route_repository.dart';
import '../routes/route_screens.dart';
import '../social/athlete_tile.dart';
import '../social/report_sheet.dart';
import '../social/social_repository.dart';
import 'activity.dart';
import 'activity_card.dart';
import 'activity_repository.dart';

const _ineligible = {
  'mock_location': 'A simulated location was used, so this does not count in rankings.',
  'too_short': 'Less than 100 m of GPS distance, so this does not count in rankings.',
  'implausible_speed':
      'Too fast for this sport, so this does not count in rankings. Was it recorded as the wrong sport?',
  'overlap': 'It overlaps another of your activities, so it does not count in rankings.',
};

class ActivityScreen extends ConsumerWidget {
  const ActivityScreen({super.key, required this.id, this.focusComment = false});
  final String id;
  final bool focusComment;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(activityProvider(id)), a = value.value, mine = a?.userId == ref.watch(userIdProvider);
    return Scaffold(
      appBar: AppBar(
        title: Text(a?.sport.label ?? 'Activity'),
        actions: [
          if (a != null) ...[
            IconButton(
              tooltip: 'Share',
              onPressed: () => _share(context, ref, a),
              icon: const Icon(Icons.ios_share_rounded),
            ),
            PopupMenuButton<VoidCallback>(
              onSelected: (f) => f(),
              itemBuilder: (_) => [
                if (mine) ...[
                  PopupMenuItem(value: () => _edit(context, a), child: const Text('Edit')),
                  PopupMenuItem(value: () => _addPhotos(context, ref, a), child: const Text('Add photos')),
                  if (a.polylines.isNotEmpty || a.distanceM >= 100)
                    PopupMenuItem(
                      value: () => showSaveRouteSheet(context, activity: a),
                      child: const Text('Save as route'),
                    ),
                  PopupMenuItem(value: () => _exportGpx(context, ref, a), child: const Text('Export GPX')),
                  PopupMenuItem(value: () => _delete(context, ref, a), child: const Text('Delete')),
                ] else
                  PopupMenuItem(
                    value: () => showReportSheet(context, type: 'activity', id: a.id),
                    child: const Text('Report'),
                  ),
              ],
            ),
          ],
        ],
      ),
      body: AsyncView(
        value,
        onRetry: () => ref.invalidate(activityProvider(id)),
        loading: const SkeletonList(itemHeight: 160, count: 4),
        builder: (a) => a == null
            ? const Notice(
                icon: Icons.lock_outline_rounded,
                title: 'Activity not available',
                body: 'It was deleted, or the athlete keeps it private.',
              )
            : _Body(a, mine: mine, focusComment: focusComment),
      ),
    );
  }

  Future<void> _share(BuildContext context, WidgetRef ref, Activity a) {
    final u = ref.read(unitsProvider), e = u.effort(a.sport, a.avgSpeed);
    return attempt(
      context,
      () => SharePlus.instance.share(
        ShareParams(
          text:
              '${a.title}\n${a.displayName}, ${a.sport.label.toLowerCase()}: ${u.distanceWithUnit(a.distanceM)} in ${formatDuration(a.durationS)} '
              '(${e.value} ${e.unit})\nRecorded with Paceon',
        ),
      ),
    );
  }

  Future<void> _exportGpx(BuildContext context, WidgetRef ref, Activity a) => attempt(context, () async {
    if (!await confirm(
      context,
      title: 'Export the full route?',
      body:
          'The file has your exact start and end points, including any part you hide from others. Share it with care.',
      action: 'Export',
      destructive: false,
    )) {
      return;
    }
    final points = await ref.read(routeRepository).gpsPoints(a.id);
    await shareFile('paceon-${a.id.substring(0, 8)}.gpx', toGpx(title: a.title, points: points), 'application/gpx+xml');
  });

  Future<void> _addPhotos(BuildContext context, WidgetRef ref, Activity a) async {
    final files = <File>[];
    await showModalBottomSheet<void>(
      context: context,
      builder: (c) => SafeArea(
        child: Padding(
          padding: const EdgeInsets.fromLTRB(16, 0, 16, 16),
          child: StatefulBuilder(
            builder: (c, set) => Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                PhotoPicker(files: files, limit: math.max(0, 8 - a.photos.length), onChanged: () => set(() {})),
                const SizedBox(height: 16),
                FilledButton(
                  onPressed: files.isEmpty ? null : () => Navigator.pop(c),
                  child: const Text('Add to activity'),
                ),
              ],
            ),
          ),
        ),
      ),
    );
    if (files.isEmpty) return;
    final store = ref.read(storeProvider), uid = ref.read(userIdProvider)!;
    for (final f in files) {
      await store.queuePhoto(uid, (
        id: p.basenameWithoutExtension(f.path),
        activityId: a.id,
        file: f.path,
        place: null,
      ));
    }
    await ref.read(syncProvider.notifier).syncNow();
  }

  Future<void> _delete(BuildContext context, WidgetRef ref, Activity a) async {
    if (!await confirm(
      context,
      title: 'Delete "${a.title}"?',
      body: 'Its route, photos, kudos and comments go too. This cannot be undone.',
      action: 'Delete',
    )) {
      return;
    }
    await ref.read(storeProvider).queueEdit(a.userId, (
      activityId: a.id,
      delete: true,
      title: a.title,
      description: '',
      visibility: a.visibility.name,
      base: a.updatedAt, //
    ));
    ref.read(activityRevision.notifier).bump();
    unawaited(ref.read(syncProvider.notifier).syncNow());
    if (context.mounted) {
      showMessage(context, 'Activity deleted');
      context.pop();
    }
  }

  void _edit(BuildContext context, Activity a) => unawaited(
    showModalBottomSheet<void>(context: context, isScrollControlled: true, builder: (_) => EditActivitySheet(a)),
  );
}

/// Writes [content] to a temporary file and opens the system share sheet.
Future<void> shareFile(String name, String content, String mime) async {
  final f = File(p.join((await getTemporaryDirectory()).path, name));
  await f.writeAsString(content, flush: true);
  try {
    await SharePlus.instance.share(ShareParams(files: [XFile(f.path, mimeType: mime)]));
  } finally {
    // The receiving app may still be reading it.
    Timer(const Duration(minutes: 2), () => f.existsSync() ? f.deleteSync() : null);
  }
}

class _Body extends ConsumerWidget {
  const _Body(this.a, {required this.mine, required this.focusComment});
  final Activity a;
  final bool mine, focusComment;

  Future<void> _flyover(
    BuildContext context,
    WidgetRef ref,
    List<List<LatLngPoint>> lines,
    List<String> pinned,
    Map<String, LatLngPoint>? places,
  ) async {
    var urls = const <String, String>{};
    if (pinned.isNotEmpty) {
      try {
        urls = await ref.read(photoUrlsProvider(a.photos.join('\n')).future);
      } catch (_) {
        // The flight is still worth seeing without the photos.
      }
    }
    if (!context.mounted) return;
    await Navigator.of(context, rootNavigator: true).push(
      MaterialPageRoute<void>(
        fullscreenDialog: true,
        builder: (_) => FlyoverScreen(
          lines: lines,
          title: a.title,
          units: ref.read(unitsProvider),
          photos: [
            for (final path in pinned)
              if (urls[path] case final url?) (place: places![path]!, url: url),
          ],
          profile: a.profile,
          distanceM: mine ? a.distanceM : null,
        ),
      ),
    );
  }

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final u = ref.watch(unitsProvider), c = context.colors, e = u.effort(a.sport, a.avgSpeed);
    // You see your exact route. Everyone else gets the version with start and end hidden.
    final exact = mine ? ref.watch(exactRouteProvider(a.id)).value : null;
    final lines = [for (final l in exact ?? a.polylines) decodePolyline(l)];
    final places = a.photos.isEmpty ? null : ref.watch(photoPlacesProvider(a.id)).value;
    final pinned = [
      for (final path in a.photos)
        if (places?[path] != null) path,
    ];
    final splits = u.imperial ? a.splitsMi : a.splitsKm;
    Widget grid(List<Widget> stats) => LayoutBuilder(
      builder: (_, box) => Wrap(
        runSpacing: 18,
        children: [for (final s in stats) SizedBox(width: box.maxWidth / 3, child: s)],
      ),
    );
    return Column(
      children: [
        Expanded(
          child: ListView(
            padding: const EdgeInsets.only(bottom: 24),
            children: [
              if (lines.isEmpty && pinned.isEmpty && exact != null)
                RoutePreview(polylines: const [], color: c.sport(a.sport), height: 96, empty: noRouteText),
              if (lines.isNotEmpty || pinned.isNotEmpty)
                SizedBox(
                  height: 300,
                  child: RouteMap(
                    key: ValueKey(exact != null),
                    lines: lines,
                    inScrollView: true,
                    initial: pinned.isEmpty ? null : places![pinned.first],
                    markers: [
                      if (lines.isNotEmpty) ...[(lines.first.first, 'start'), (lines.last.last, 'end')],
                    ],
                    photos: [for (final path in pinned) places![path]!],
                    onPhoto: (i) => attempt(context, () async {
                      final url = (await ref.read(photoUrlsProvider(a.photos.join('\n')).future))[pinned[i]];
                      if (url != null && context.mounted) {
                        showPhoto(context, NetworkImage(url), 'Activity photo ${a.photos.indexOf(pinned[i]) + 1}');
                      }
                    }),
                  ),
                ),
              if (FlyoverPath(lines).total >= 100)
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
                  child: FilledButton.icon(
                    onPressed: () => attempt(context, () => _flyover(context, ref, lines, pinned, places)),
                    icon: const Icon(Icons.flight_takeoff_rounded, size: 20),
                    label: const Text('Flyover'),
                  ),
                ),
              Padding(
                padding: const EdgeInsets.fromLTRB(16, 16, 16, 0),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    InkWell(
                      onTap: () => context.push('/athlete/${a.userId}'),
                      child: Row(
                        children: [
                          Avatar(name: a.displayName, path: a.avatarPath),
                          const SizedBox(width: 12),
                          Expanded(
                            child: Column(
                              crossAxisAlignment: CrossAxisAlignment.start,
                              children: [
                                Text(a.displayName, style: context.text.titleSmall),
                                Text(
                                  '${formatWhen(a.startedAt)}${mine ? ', ${a.visibility.label.toLowerCase()}' : ''}',
                                  style: context.text.labelMedium,
                                ),
                              ],
                            ),
                          ),
                          Icon(sportIcon(a.sport), color: c.sport(a.sport), semanticLabel: a.sport.label),
                        ],
                      ),
                    ),
                    const SizedBox(height: 14),
                    Semantics(header: true, child: Text(a.title, style: context.text.headlineMedium)),
                    if (a.description.isNotEmpty)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(a.description, style: context.text.bodyLarge),
                      ),
                    const SizedBox(height: 20),
                    Row(
                      crossAxisAlignment: CrossAxisAlignment.end,
                      children: [
                        CountUp(
                          a.distanceM,
                          format: u.distance,
                          style: display(64, color: c.ink),
                        ),
                        Padding(
                          padding: const EdgeInsets.only(left: 6, bottom: 8),
                          child: Text(
                            u.distanceLabel,
                            style: display(26, color: c.muted, weight: FontWeight.w600),
                          ),
                        ),
                      ],
                    ),
                    const SizedBox(height: 18),
                    grid([
                      Stat('Time', formatDuration(a.durationS)),
                      Stat(e.label, e.value, unit: e.unit),
                      Stat('Climb', u.climb(a.elevationGain), unit: u.climbLabel),
                      a.sport.usesPace
                          ? Stat('Avg speed', u.speed(a.avgSpeed), unit: u.speedLabel)
                          : Stat('Avg pace', u.pace(a.avgSpeed), unit: u.paceLabel),
                      Stat('Max speed', u.speed(a.maxSpeed), unit: u.speedLabel),
                      Stat('Total time', formatDuration(a.elapsedS)),
                    ]),
                    if (mine && a.ineligibleReason != null)
                      Padding(
                        padding: const EdgeInsets.only(top: 16),
                        child: Text(_ineligible[a.ineligibleReason] ?? '', style: context.text.bodySmall),
                      ),
                  ],
                ),
              ),
              if (a.photos.isNotEmpty) ...[
                const SizedBox(height: 20),
                PhotoStrip(
                  paths: a.photos,
                  height: 220,
                  onLongPress: !mine
                      ? null
                      : (path) async {
                          if (!await confirm(
                            context,
                            title: 'Remove this photo?',
                            body: 'It will be deleted from the activity.',
                            action: 'Remove',
                          )) {
                            return;
                          }
                          if (!context.mounted) return;
                          if (await attempt(context, () => ref.read(activityRepository).deletePhoto(path))) {
                            ref.read(activityRevision.notifier).bump();
                          }
                        },
                ),
              ],
              Padding(
                padding: const EdgeInsets.symmetric(horizontal: 16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    if (a.profile.length > 2) ...[
                      const SizedBox(height: 20),
                      ElevationPanel(profile: a.profile, units: u, color: c.chart(a.sport)),
                    ],
                    if (splits.length > 1) ...[
                      const SectionTitle('Splits'),
                      SplitsTable(splits: splits, units: u, usesPace: a.sport.usesPace, color: c.chart(a.sport)),
                    ],
                    const SizedBox(height: 16),
                    const Divider(),
                    Row(
                      children: [
                        KudosButton(a),
                        TextButton(
                          onPressed: () => context.push('/activity/${a.id}/kudos'),
                          child: const Text('See who'),
                        ),
                      ],
                    ),
                    const Divider(),
                    CommentList(a, mine: mine),
                  ],
                ),
              ),
            ],
          ),
        ),
        CommentBox(a.id, autofocus: focusComment),
      ],
    );
  }
}

class ElevationPanel extends StatelessWidget {
  const ElevationPanel({super.key, required this.profile, required this.units, required this.color});
  final List<({double metres, double altitude})> profile;
  final Units units;
  final Color color;

  @override
  Widget build(BuildContext context) {
    final alt = units.imperial ? 3.28084 : 1.0;
    final spots = [for (final q in profile) (x: q.metres / units.distanceUnit, y: q.altitude * alt)];
    String text(double v) => '${v.round()} ${units.climbLabel}';
    return ChartPanel(
      title: 'Elevation',
      columns: const ('Distance', 'Altitude'),
      points: [
        for (var i = 0; i < spots.length; i += math.max(1, spots.length ~/ 12))
          (
            label: '${spots[i].x.toStringAsFixed(1)} ${units.distanceLabel}',
            detail: text(spots[i].y),
            value: spots[i].y,
          ),
      ],
      chart: TrendChart(
        spots: spots,
        color: color,
        dots: false,
        fill: true,
        xInterval: niceInterval(spots.last.x),
        yAxis: (v) => '${v.round()}',
        xAxis: (v) => v % 1 == 0 ? '${v.round()}' : v.toStringAsFixed(1),
        tooltip: (x, y) => '${x.toStringAsFixed(2)} ${units.distanceLabel}\n${text(y)}',
      ),
    );
  }
}

class SplitsTable extends StatelessWidget {
  const SplitsTable({
    super.key,
    required this.splits,
    required this.units,
    required this.usesPace,
    required this.color,
  });
  final List<({double metres, double seconds})> splits;
  final Units units;
  final bool usesPace;
  final Color color;

  @override
  Widget build(BuildContext context) {
    double speed(({double metres, double seconds}) s) => s.seconds <= 0 ? 0 : s.metres / s.seconds;
    final best = splits.map(speed).reduce(math.max);
    return Column(
      children: [
        for (final (i, s) in splits.indexed)
          MergeSemantics(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 5),
              child: Row(
                children: [
                  SizedBox(
                    width: 48,
                    child: Text(
                      s.metres < units.distanceUnit - 1 ? units.distance(s.metres) : '${i + 1}',
                      style: display(18, color: context.colors.muted, weight: FontWeight.w600),
                      semanticsLabel: 'Split ${i + 1}',
                    ),
                  ),
                  Expanded(
                    child: FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: best == 0 ? 0 : (speed(s) / best).clamp(.02, 1),
                      child: Container(
                        height: 14,
                        decoration: BoxDecoration(
                          color: color,
                          borderRadius: const BorderRadius.horizontal(right: Radius.circular(4)),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 84,
                    child: Text(
                      usesPace
                          ? '${units.pace(speed(s))} ${units.paceLabel}'
                          : '${units.speed(speed(s))} ${units.speedLabel}',
                      textAlign: TextAlign.end,
                      style: display(18, color: context.colors.ink, weight: FontWeight.w600),
                    ),
                  ),
                ],
              ),
            ),
          ),
      ],
    );
  }
}

class CommentList extends ConsumerWidget {
  const CommentList(this.a, {super.key, required this.mine});
  final Activity a;
  final bool mine;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final me = ref.watch(userIdProvider), repo = ref.read(activityRepository);
    Future<void> run(Future<void> Function() f) async {
      if (await attempt(context, f)) ref.invalidate(commentsProvider(a.id));
    }

    Future<void> edit(Comment c) async {
      final text = TextEditingController(text: c.body);
      final body = await showDialog<String>(
        context: context,
        builder: (d) => AlertDialog(
          title: const Text('Edit comment'),
          content: TextField(controller: text, autofocus: true, maxLength: 1000, minLines: 1, maxLines: 5),
          actions: [
            TextButton(onPressed: () => Navigator.pop(d), child: const Text('Cancel')),
            TextButton(onPressed: () => Navigator.pop(d, text.text.trim()), child: const Text('Save')),
          ],
        ),
      );
      if (body != null && body.isNotEmpty && body != c.body) await run(() => repo.editComment(c.id, body));
    }

    return AsyncView(
      ref.watch(commentsProvider(a.id)),
      onRetry: () => ref.invalidate(commentsProvider(a.id)),
      loading: const Padding(padding: EdgeInsets.only(top: 16), child: Skeleton(height: 48)),
      builder: (list) => list.isEmpty
          ? Padding(
              padding: const EdgeInsets.symmetric(vertical: 20),
              child: Text('No comments yet.', style: context.text.bodyMedium!.copyWith(color: context.colors.muted)),
            )
          : Column(
              children: [
                for (final c in list)
                  Padding(
                    padding: const EdgeInsets.only(top: 14),
                    child: Row(
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        GestureDetector(
                          onTap: () => context.push('/athlete/${c.userId}'),
                          child: Avatar(name: c.name, path: c.avatarPath, size: 34),
                        ),
                        const SizedBox(width: 10),
                        Expanded(
                          child: Column(
                            crossAxisAlignment: CrossAxisAlignment.start,
                            children: [
                              Text.rich(
                                TextSpan(
                                  text: c.name,
                                  style: context.text.titleSmall,
                                  children: [
                                    TextSpan(
                                      text: '  ${formatAgo(c.createdAt)}${c.edited ? ', edited' : ''}',
                                      style: context.text.labelMedium,
                                    ),
                                  ],
                                ),
                              ),
                              Text(c.body, style: context.text.bodyMedium),
                            ],
                          ),
                        ),
                        PopupMenuButton<VoidCallback>(
                          tooltip: 'Comment options',
                          icon: Icon(Icons.more_horiz_rounded, color: context.colors.muted),
                          onSelected: (f) => f(),
                          itemBuilder: (_) => [
                            if (c.userId == me) PopupMenuItem(value: () => edit(c), child: const Text('Edit')),
                            if (c.userId == me || mine)
                              PopupMenuItem(
                                value: () => run(() => repo.deleteComment(c.id)),
                                child: const Text('Delete'),
                              ),
                            if (c.userId != me)
                              PopupMenuItem(
                                value: () => showReportSheet(context, type: 'comment', id: c.id),
                                child: const Text('Report'),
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

class CommentBox extends ConsumerStatefulWidget {
  const CommentBox(this.activityId, {super.key, this.autofocus = false});
  final String activityId;
  final bool autofocus;
  @override
  ConsumerState<CommentBox> createState() => _CommentBoxState();
}

class _CommentBoxState extends ConsumerState<CommentBox> {
  final _text = TextEditingController();
  bool _busy = false;

  @override
  void dispose() {
    _text.dispose();
    super.dispose();
  }

  Future<void> _send() async {
    if (_text.text.trim().isEmpty) return;
    setState(() => _busy = true);
    if (await attempt(context, () => ref.read(activityRepository).addComment(widget.activityId, _text.text))) {
      _text.clear();
      ref.invalidate(commentsProvider(widget.activityId));
    }
    if (mounted) setState(() => _busy = false);
  }

  @override
  Widget build(BuildContext context) => DecoratedBox(
    decoration: BoxDecoration(
      color: context.colors.surface,
      border: Border(top: BorderSide(color: context.colors.line)),
    ),
    child: SafeArea(
      top: false,
      child: Padding(
        padding: const EdgeInsets.fromLTRB(16, 8, 8, 8),
        child: Row(
          children: [
            Expanded(
              child: TextField(
                controller: _text,
                autofocus: widget.autofocus,
                minLines: 1,
                maxLines: 4,
                maxLength: 1000,
                textCapitalization: TextCapitalization.sentences,
                decoration: const InputDecoration(hintText: 'Add a comment', counterText: ''),
              ),
            ),
            IconButton(
              tooltip: 'Post comment',
              onPressed: _busy ? null : _send,
              color: context.colors.voltInk,
              icon: const Icon(Icons.send_rounded),
            ),
          ],
        ),
      ),
    ),
  );
}

class EditActivitySheet extends ConsumerStatefulWidget {
  const EditActivitySheet(this.a, {super.key});
  final Activity a;
  @override
  ConsumerState<EditActivitySheet> createState() => _EditActivityState();
}

class _EditActivityState extends ConsumerState<EditActivitySheet> {
  late final _title = TextEditingController(text: widget.a.title),
      _description = TextEditingController(text: widget.a.description);
  late ActivityVisibility _visibility = widget.a.visibility;
  final _form = GlobalKey<FormState>();

  @override
  void dispose() {
    _title.dispose();
    _description.dispose();
    super.dispose();
  }

  /// Queued on the phone first, so editing works offline.
  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    await ref.read(storeProvider).queueEdit(widget.a.userId, (
      activityId: widget.a.id,
      delete: false,
      title: _title.text.trim(),
      description: _description.text.trim(),
      visibility: _visibility.name,
      base: widget.a.updatedAt,
    ));
    await ref.read(syncProvider.notifier).syncNow();
    ref.read(activityRevision.notifier).bump();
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
              maxLength: 100,
              validator: (v) => (v ?? '').trim().isEmpty ? 'Give it a title' : null,
              decoration: const InputDecoration(labelText: 'Title'),
            ),
            TextFormField(
              controller: _description,
              maxLength: 2000,
              minLines: 2,
              maxLines: 6,
              decoration: const InputDecoration(labelText: 'Description', alignLabelWithHint: true),
            ),
            const SizedBox(height: 8),
            Align(
              alignment: Alignment.centerLeft,
              child: VisibilityPicker(value: _visibility, onChanged: (v) => setState(() => _visibility = v)),
            ),
            const SizedBox(height: 20),
            ActionButton('Save changes', onPressed: _save),
          ],
        ),
      ),
    ),
  );
}

final _kudosProvider = FutureProvider.autoDispose.family<List<Map<String, dynamic>>, String>(
  (ref, id) => ref.watch(activityRepository).kudos(id),
);

class KudosScreen extends ConsumerWidget {
  const KudosScreen({super.key, required this.id});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) => Scaffold(
    appBar: AppBar(title: const Text('Kudos')),
    body: AsyncView(
      ref.watch(_kudosProvider(id)),
      onRetry: () => ref.invalidate(_kudosProvider(id)),
      builder: (list) => list.isEmpty
          ? const Notice(
              icon: Icons.back_hand_outlined,
              title: 'No kudos yet',
              body: 'People who give kudos appear here.',
            )
          : ListView(
              padding: const EdgeInsets.all(16),
              children: [
                for (final k in list) AthleteTile(Athlete.fromJson(k['profiles']), trailing: const SizedBox.shrink()),
              ],
            ),
    ),
  );
}
