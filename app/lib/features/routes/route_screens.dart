import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:geolocator/geolocator.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/providers.dart';
import '../../core/sport.dart';
import '../../core/theme.dart';
import '../../core/widgets/route_view.dart';
import '../../core/widgets/ui.dart';
import '../activities/activity.dart';
import '../activities/activity_screen.dart';
import '../record/engine/geo.dart';
import '../record/engine/route_follower.dart';
import '../record/location_source.dart';
import '../social/report_sheet.dart';
import 'route_repository.dart';

/// A one-off position for "near me". Explains itself when it cannot get one.
Future<LatLngPoint?> locateMe(BuildContext context) async {
  final a = await DeviceLocation.access(request: true);
  if (a != LocationAccess.granted && a != LocationAccess.approximate) {
    if (context.mounted) {
      showMessage(
        context,
        a == LocationAccess.serviceOff
            ? 'Turn on location to see what is near you.'
            : 'Allow location in the app settings to see what is near you.',
      );
    }
    return null;
  }
  try {
    final p =
        await Geolocator.getLastKnownPosition() ??
        await Geolocator.getCurrentPosition(
          locationSettings: const LocationSettings(accuracy: LocationAccuracy.medium, timeLimit: Duration(seconds: 15)),
        );
    return (lat: p.latitude, lng: p.longitude);
  } on TimeoutException {
    if (context.mounted) showMessage(context, 'Your position could not be found. Try again outdoors.');
    return null;
  }
}

class RouteCard extends ConsumerWidget {
  const RouteCard(this.r, {super.key});
  final SavedRoute r;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final u = ref.watch(unitsProvider);
    return Panel(
      padding: EdgeInsets.zero,
      onTap: () => context.push('/route/${r.id}'),
      child: Row(
        children: [
          SizedBox(
            width: 116,
            child: RoutePreview(polylines: r.polylines, color: context.colors.sport(r.sport), height: 104),
          ),
          Expanded(
            child: Padding(
              padding: const EdgeInsets.all(14),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(r.name, style: context.text.titleMedium, maxLines: 1, overflow: TextOverflow.ellipsis),
                  const SizedBox(height: 4),
                  Text(u.distanceWithUnit(r.distance, digits: 1), style: display(24, color: context.colors.ink)),
                  const SizedBox(height: 4),
                  Text(
                    [
                      r.sport.label,
                      ?r.difficulty,
                      if (r.climb != null) '${u.climb(r.climb)} ${u.climbLabel} climb',
                    ].join(', '),
                    style: context.text.labelMedium,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                ],
              ),
            ),
          ),
        ],
      ),
    );
  }
}

class MyRoutesScreen extends ConsumerWidget {
  const MyRoutesScreen({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    Widget list(FutureProvider<List<SavedRoute>> p, String title, String body) => AsyncView(
      ref.watch(p),
      onRetry: () => ref.invalidate(p),
      loading: const SkeletonList(itemHeight: 104),
      builder: (routes) => routes.isEmpty
          ? Notice(
              icon: Icons.route_rounded,
              title: title,
              body: body,
              action: 'Draw a route',
              onAction: () => context.push('/routes/new'),
            )
          : ListView.separated(
              padding: const EdgeInsets.all(16),
              itemCount: routes.length,
              separatorBuilder: (_, _) => const SizedBox(height: 12),
              itemBuilder: (_, i) => RouteCard(routes[i]),
            ),
    );
    return DefaultTabController(
      length: 2,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Routes'),
          actions: [
            IconButton(
              tooltip: 'Draw a route',
              onPressed: () => context.push('/routes/new'),
              icon: const Icon(Icons.add_rounded),
            ),
          ],
          bottom: const TabBar(
            tabs: [
              Tab(text: 'Favourites'),
              Tab(text: 'Created by you'),
            ],
          ),
        ),
        body: TabBarView(
          children: [
            list(
              favouriteRoutesProvider,
              'No favourites yet',
              'Save routes you like in Explore and they will be here.',
            ),
            list(myRoutesProvider, 'You have not made a route', 'Draw one on the map, or save one from an activity.'),
          ],
        ),
      ),
    );
  }
}

class RouteScreen extends ConsumerWidget {
  const RouteScreen({super.key, required this.id});
  final String id;

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final value = ref.watch(routeProvider(id)),
        r = value.value,
        u = ref.watch(unitsProvider),
        repo = ref.read(routeRepository);
    final mine = r?.ownerId == ref.watch(userIdProvider);
    void refresh() {
      ref
        ..invalidate(routeProvider(id))
        ..invalidate(favouriteRoutesProvider)
        ..invalidate(myRoutesProvider);
    }

    return Scaffold(
      appBar: AppBar(
        title: const Text('Route'),
        actions: [
          if (r != null)
            mine
                ? IconButton(
                    tooltip: 'Delete route',
                    icon: const Icon(Icons.delete_outline_rounded),
                    onPressed: () => attempt(context, () async {
                      if (!await confirm(
                        context,
                        title: 'Delete this route?',
                        body: 'It also disappears from other people\'s favourites.',
                        action: 'Delete',
                      )) {
                        return;
                      }
                      await repo.delete(id);
                      refresh();
                      if (context.mounted) context.pop();
                    }),
                  )
                : IconButton(
                    tooltip: 'Report route',
                    icon: const Icon(Icons.flag_outlined),
                    onPressed: () => showReportSheet(context, type: 'route', id: id),
                  ),
        ],
      ),
      body: AsyncView(
        value,
        onRetry: () => ref.invalidate(routeProvider(id)),
        loading: const SkeletonList(itemHeight: 200, count: 3),
        builder: (r) {
          if (r == null) {
            return const Notice(
              icon: Icons.route_rounded,
              title: 'Route not available',
              body: 'It was deleted, or its owner keeps it private.',
            );
          }
          final lines = [for (final l in r.polylines) decodePolyline(l)];
          return ListView(
            children: [
              SizedBox(
                height: 340,
                child: RouteMap(
                  lines: lines,
                  inScrollView: true,
                  markers: [(lines.first.first, 'start'), (lines.last.last, 'end')],
                ),
              ),
              Padding(
                padding: const EdgeInsets.all(16),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(r.name, style: context.text.headlineMedium),
                    InkWell(
                      onTap: () => context.push('/athlete/${r.ownerId}'),
                      child: Padding(
                        padding: const EdgeInsets.symmetric(vertical: 6),
                        child: Text(
                          'By ${r.ownerName}${r.isPublic ? '' : ', only visible to you'}',
                          style: context.text.labelMedium,
                        ),
                      ),
                    ),
                    if (r.description.isNotEmpty) Text(r.description, style: context.text.bodyLarge),
                    const SizedBox(height: 16),
                    Row(
                      children: [
                        Expanded(child: Stat('Distance', u.distance(r.distance), unit: u.distanceLabel, size: 34)),
                        Expanded(child: Stat('Climb', u.climb(r.climb), unit: u.climbLabel, size: 34)),
                        Expanded(
                          child: Stat(
                            'Difficulty',
                            r.difficulty == null
                                ? '--'
                                : '${r.difficulty![0].toUpperCase()}${r.difficulty!.substring(1)}',
                            size: 34,
                          ),
                        ),
                      ],
                    ),
                    if (r.difficulty == null)
                      Padding(
                        padding: const EdgeInsets.only(top: 8),
                        child: Text(
                          'Drawn routes have no elevation data, so they are not rated.',
                          style: context.text.bodySmall,
                        ),
                      ),
                    const SizedBox(height: 20),
                    ActionButton(
                      'Follow this route',
                      icon: Icons.navigation_outlined,
                      onPressed: () async {
                        final recorder = ref.read(recorderProvider);
                        if (!recorder.active) await recorder.prepare(r.sport);
                        recorder.follow(
                          PlannedRoute(id: r.id, name: r.name, polylines: r.polylines, distanceM: r.distance),
                        );
                        if (context.mounted) unawaited(context.push('/record'));
                      },
                    ),
                    const SizedBox(height: 12),
                    ActionButton(
                      r.saved ? 'Remove from favourites' : 'Save to favourites',
                      outlined: true,
                      icon: r.saved ? Icons.bookmark_remove_outlined : Icons.bookmark_add_outlined,
                      onPressed: () async {
                        await repo.setSaved(id, !r.saved);
                        refresh();
                      },
                    ),
                    if (r.profile.length > 2) ...[
                      const SizedBox(height: 20),
                      ElevationPanel(profile: r.profile, units: u, color: context.colors.chart(r.sport)),
                    ],
                  ],
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}

class DrawRouteScreen extends StatefulWidget {
  const DrawRouteScreen({super.key});
  @override
  State<DrawRouteScreen> createState() => _DrawRouteState();
}

class _DrawRouteState extends State<DrawRouteScreen> {
  final _points = <LatLngPoint>[];
  LatLngPoint? _start;
  bool _ready = false;

  @override
  void initState() {
    super.initState();
    WidgetsBinding.instance.addPostFrameCallback((_) async {
      final p = await locateMe(context);
      if (mounted) {
        setState(() {
          _start = p;
          _ready = true;
        });
      }
    });
  }

  double get _distance {
    var d = 0.0;
    for (var i = 1; i < _points.length; i++) {
      d += haversine(_points[i - 1].lat, _points[i - 1].lng, _points[i].lat, _points[i].lng);
    }
    return d;
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: const Text('Draw a route'),
      actions: [
        IconButton(
          tooltip: 'Undo last point',
          onPressed: _points.isEmpty ? null : () => setState(_points.removeLast),
          icon: const Icon(Icons.undo_rounded),
        ),
      ],
    ),
    body: Column(
      children: [
        Expanded(
          child: !_ready
              ? const Center(child: CircularProgressIndicator())
              : RouteMap(
                  initial: _start,
                  lines: [List.of(_points)],
                  markers: [
                    for (final (i, p) in _points.indexed)
                      (p, i == 0 ? 'start' : (i == _points.length - 1 ? 'end' : 'tap')),
                  ],
                  onTap: (p) => _points.length >= 2000
                      ? showMessage(context, 'A route can have up to 2,000 points.')
                      : setState(() => _points.add(p)),
                ),
        ),
        SafeArea(
          top: false,
          child: Padding(
            padding: const EdgeInsets.all(16),
            child: Consumer(
              builder: (context, ref, _) {
                final u = ref.watch(unitsProvider);
                return Row(
                  children: [
                    Expanded(
                      child: _points.length < 2
                          ? Text(
                              'Tap the map to add points. They are joined with straight lines.',
                              style: context.text.bodyMedium,
                            )
                          : Stat('Distance', u.distance(_distance), unit: u.distanceLabel, size: 34),
                    ),
                    const SizedBox(width: 12),
                    FilledButton(
                      onPressed: _distance < 100 ? null : () => showSaveRouteSheet(context, points: _points),
                      child: const Text('Save route'),
                    ),
                  ],
                );
              },
            ),
          ),
        ),
      ],
    ),
  );
}

Future<void> showSaveRouteSheet(BuildContext context, {Activity? activity, List<LatLngPoint>? points}) =>
    showModalBottomSheet<void>(
      context: context,
      isScrollControlled: true,
      builder: (_) => _SaveRouteSheet(activity: activity, points: points),
    );

class _SaveRouteSheet extends ConsumerStatefulWidget {
  const _SaveRouteSheet({this.activity, this.points});
  final Activity? activity;
  final List<LatLngPoint>? points;
  @override
  ConsumerState<_SaveRouteSheet> createState() => _SaveRouteState();
}

class _SaveRouteState extends ConsumerState<_SaveRouteSheet> {
  late final _name = TextEditingController(text: widget.activity?.title);
  final _description = TextEditingController(), _form = GlobalKey<FormState>();
  late Sport _sport = widget.activity?.sport ?? Sport.run;
  bool _public = false;

  @override
  void dispose() {
    _name.dispose();
    _description.dispose();
    super.dispose();
  }

  Future<void> _save() async {
    if (!_form.currentState!.validate()) return;
    final id = await ref
        .read(routeRepository)
        .create(
          name: _name.text,
          description: _description.text,
          sport: _sport,
          public: _public,
          activityId: widget.activity?.id,
          points: widget.points,
        );
    ref.invalidate(myRoutesProvider);
    if (!mounted) return;
    final router = GoRouter.of(context);
    Navigator.pop(context);
    unawaited(widget.points == null ? router.push('/route/$id') : router.pushReplacement('/route/$id'));
  }

  @override
  Widget build(BuildContext context) => SafeArea(
    child: Form(
      key: _form,
      child: SingleChildScrollView(
        padding: EdgeInsets.fromLTRB(16, 0, 16, 16 + MediaQuery.viewInsetsOf(context).bottom),
        child: Column(
          mainAxisSize: MainAxisSize.min,
          crossAxisAlignment: CrossAxisAlignment.start,
          children: [
            Text('Save route', style: context.text.titleLarge),
            const SizedBox(height: 12),
            TextFormField(
              controller: _name,
              maxLength: 80,
              validator: (v) => (v ?? '').trim().isEmpty ? 'Give the route a name' : null,
              decoration: const InputDecoration(labelText: 'Name'),
            ),
            TextFormField(
              controller: _description,
              maxLength: 500,
              minLines: 1,
              maxLines: 4,
              decoration: const InputDecoration(labelText: 'What should people know? (optional)'),
            ),
            const SizedBox(height: 8),
            Wrap(
              spacing: 8,
              children: [
                for (final s in Sport.values)
                  ChoiceChip(
                    label: Text(s.label),
                    selected: s == _sport,
                    onSelected: (_) => setState(() => _sport = s),
                  ),
              ],
            ),
            SwitchListTile(
              contentPadding: EdgeInsets.zero,
              value: _public,
              onChanged: (v) => setState(() => _public = v),
              title: const Text('Share with everyone'),
              subtitle: Text(
                widget.activity == null
                    ? 'Anyone can find it in Explore. Do not start it at your home. You cannot change this later.'
                    : 'Anyone can find it in Explore. Your hidden start and end are left out. You cannot change this later.',
              ),
            ),
            const SizedBox(height: 12),
            ActionButton('Save route', onPressed: _save),
          ],
        ),
      ),
    ),
  );
}
