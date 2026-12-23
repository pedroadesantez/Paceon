import 'dart:async';

import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/db.dart';
import '../../core/providers.dart';
import '../../core/sport.dart';
import '../../core/widgets/ui.dart';
import '../activities/activity.dart';
import '../activities/activity_card.dart';
import '../communities/community_screens.dart';
import '../record/engine/geo.dart';
import '../routes/route_repository.dart';
import '../routes/route_screens.dart';
import '../social/athlete_tile.dart';
import '../social/social_repository.dart';

class ExploreScreen extends ConsumerStatefulWidget {
  const ExploreScreen({super.key});
  @override
  ConsumerState<ExploreScreen> createState() => _ExploreState();
}

class _ExploreState extends ConsumerState<ExploreScreen> {
  final _search = TextEditingController();
  Timer? _debounce;
  String _query = '';
  Sport? _sport;
  LatLngPoint? _near;
  int _length = 0; // index into _lengths

  static const _lengths = [
    ('Any length', 0.0, null),
    ('Under 5 km', 0.0, 5000.0),
    ('5 to 15 km', 5000.0, 15000.0),
    ('Over 15 km', 15000.0, null),
  ];

  @override
  void dispose() {
    _debounce?.cancel();
    _search.dispose();
    super.dispose();
  }

  void _typed(String v) {
    _debounce?.cancel();
    _debounce = Timer(const Duration(milliseconds: 350), () => setState(() => _query = v.trim()));
  }

  Future<void> _toggleNear() async {
    if (_near != null) return setState(() => _near = null);
    final p = await locateMe(context);
    if (mounted && p != null) setState(() => _near = p);
  }

  String get _like => '%${_query.replaceAll(RegExp(r'[%_\\]'), '')}%';

  @override
  Widget build(BuildContext context) {
    final db = ref.watch(supabaseProvider);
    ref.watch(activityRevision);
    Widget filters({bool length = false, bool near = true}) => Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        SportFilter(
          value: _sport,
          onChanged: (s) => setState(() => _sport = s),
          padding: const EdgeInsets.fromLTRB(16, 12, 16, 0),
        ),
        if (near)
          SingleChildScrollView(
            scrollDirection: Axis.horizontal,
            padding: const EdgeInsets.fromLTRB(16, 8, 16, 0),
            child: Row(
              children: [
                ChoiceChip(label: const Text('Near me'), selected: _near != null, onSelected: (_) => _toggleNear()),
                if (length)
                  for (final (i, l) in _lengths.indexed)
                    Padding(
                      padding: const EdgeInsets.only(left: 8),
                      child: ChoiceChip(
                        label: Text(l.$1),
                        selected: i == _length,
                        onSelected: (_) => setState(() => _length = i),
                      ),
                    ),
              ],
            ),
          ),
        const SizedBox(height: 12),
      ],
    );
    String where(String nothing) => _near == null ? nothing : 'Nothing within 25 km. Turn off "Near me" to see more.';

    final tabs = <(String, Widget)>[
      (
        'Activities',
        PagedList<Activity>(
          key: ValueKey(('a', _sport, _near)),
          header: filters(),
          skeletonHeight: 260,
          load: (l) async => [
            for (final r in await db.rows('discover_activities', {
              'p_lat': _near?.lat,
              'p_lng': _near?.lng,
              'p_sport': _sport?.name,
              'p_limit': 20,
              'p_offset': l.length,
            }))
              Activity.fromJson(r),
          ],
          itemBuilder: (_, a) => ActivityCard(a),
          empty: Notice(
            icon: Icons.local_fire_department_outlined,
            title: 'No public activities yet',
            body: where('The most appreciated activities of the last 30 days appear here.'),
          ),
        ),
      ),
      (
        'Athletes',
        PagedList<Athlete>(
          key: ValueKey(('p', _query)),
          header: const SizedBox(height: 12),
          gap: 4,
          load: (l) => ref.read(socialRepository).search(_query, l.length),
          itemBuilder: (_, a) => AthleteTile(a),
          empty: Notice(
            icon: Icons.person_search_rounded,
            title: _query.isEmpty ? 'No other athletes yet' : 'No athletes found',
            body: _query.isEmpty ? 'Invite someone you train with.' : 'Check the spelling, or search by username.',
          ),
        ),
      ),
      (
        'Routes',
        PagedList<SavedRoute>(
          key: ValueKey(('r', _sport, _near, _length)),
          header: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              filters(length: true),
              ListTile(
                leading: const Icon(Icons.bookmarks_outlined),
                title: const Text('Your routes'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => context.push('/routes'),
              ),
            ],
          ),
          skeletonHeight: 104,
          load: (l) => ref
              .read(routeRepository)
              .discover(
                near: _near,
                sport: _sport,
                min: _lengths[_length].$2,
                max: _lengths[_length].$3,
                offset: l.length,
              ),
          itemBuilder: (_, r) => RouteCard(r),
          empty: Notice(
            icon: Icons.route_rounded,
            title: 'No routes found',
            body: where('Draw one and share it with everyone.'),
            action: 'Draw a route',
            onAction: () => context.push('/routes/new'),
          ),
        ),
      ),
      (
        'Communities',
        PagedList<JsonRow>(
          key: ValueKey(('c', _sport, _query)),
          header: Column(
            crossAxisAlignment: CrossAxisAlignment.start,
            children: [
              filters(near: false),
              ListTile(
                leading: const Icon(Icons.group_add_outlined),
                title: const Text('Start a community'),
                trailing: const Icon(Icons.chevron_right_rounded),
                onTap: () => context.push('/communities/new'),
              ),
            ],
          ),
          load: (l) {
            var q = db.from('community_cards').select();
            if (_query.isNotEmpty) q = q.or('name.ilike."$_like",city.ilike."$_like"');
            if (_sport != null) q = q.eq('sport', _sport!.name);
            return q.order('members', ascending: false).order('id', ascending: true).range(l.length, l.length + 19);
          },
          itemBuilder: (_, c) => CommunityCard(c),
          empty: const Notice(
            icon: Icons.groups_rounded,
            title: 'No communities found',
            body: 'Start one for your club, town or training group.',
          ),
        ),
      ),
      (
        'Events',
        PagedList<JsonRow>(
          key: ValueKey(('e', _sport, _query)),
          header: filters(near: false),
          load: (l) {
            var q = db.from('event_cards').select().gt('starts_at', DateTime.now().toUtc().toIso8601String());
            if (_query.isNotEmpty) q = q.or('title.ilike."$_like",city.ilike."$_like",meeting_place.ilike."$_like"');
            if (_sport != null) q = q.eq('sport', _sport!.name);
            return q.order('starts_at', ascending: true).order('id', ascending: true).range(l.length, l.length + 19);
          },
          itemBuilder: (_, e) => EventCard(e, key: ValueKey(e['id'])),
          empty: const Notice(
            icon: Icons.event_outlined,
            title: 'No upcoming events',
            body: 'Search for your town, or add an event to a community you run.',
          ),
        ),
      ),
    ];
    return DefaultTabController(
      length: tabs.length,
      child: Scaffold(
        appBar: AppBar(
          title: const Text('Explore'),
          actions: [
            IconButton(
              tooltip: 'Challenges',
              onPressed: () => context.push('/challenges'),
              icon: const Icon(Icons.emoji_events_outlined),
            ),
          ],
          bottom: PreferredSize(
            preferredSize: const Size.fromHeight(112),
            child: Column(
              children: [
                Padding(
                  padding: const EdgeInsets.fromLTRB(16, 4, 16, 8),
                  child: Builder(
                    builder: (context) => TextField(
                      controller: _search,
                      onChanged: _typed,
                      onTap: () {
                        // Activities and routes are filtered, not searched by text.
                        final t = DefaultTabController.of(context);
                        if (t.index == 0 || t.index == 2) t.animateTo(1);
                      },
                      textInputAction: TextInputAction.search,
                      decoration: InputDecoration(
                        hintText: 'Athletes, communities, events',
                        prefixIcon: const Icon(Icons.search_rounded),
                        isDense: true,
                        suffixIcon: _query.isEmpty
                            ? null
                            : IconButton(
                                tooltip: 'Clear search',
                                icon: const Icon(Icons.close_rounded),
                                onPressed: () {
                                  _search.clear();
                                  setState(() => _query = '');
                                },
                              ),
                      ),
                    ),
                  ),
                ),
                TabBar(
                  isScrollable: true,
                  tabAlignment: TabAlignment.start,
                  tabs: [for (final t in tabs) Tab(text: t.$1)],
                ),
              ],
            ),
          ),
        ),
        body: TabBarView(children: [for (final t in tabs) t.$2]),
      ),
    );
  }
}
