import 'dart:convert';
import 'dart:io';

import 'package:camera/camera.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';
import 'package:paceon/core/format.dart';
import 'package:paceon/core/map_type.dart';
import 'package:paceon/core/providers.dart';
import 'package:paceon/core/router.dart';
import 'package:paceon/core/shell.dart';
import 'package:paceon/core/sport.dart';
import 'package:paceon/core/theme.dart';
import 'package:paceon/core/widgets/charts.dart';
import 'package:paceon/core/widgets/route_view.dart';
import 'package:paceon/core/widgets/ui.dart';
import 'package:paceon/features/auth/auth_screens.dart';
import 'package:paceon/features/auth/auth_service.dart';
import 'package:paceon/features/activities/activity.dart';
import 'package:paceon/features/activities/activity_card.dart';
import 'package:paceon/features/activities/activity_repository.dart';
import 'package:paceon/features/record/camera_screen.dart';
import 'package:paceon/features/record/engine/track.dart';
import 'package:paceon/features/record/engine/track_engine.dart';
import 'package:paceon/features/record/record_screen.dart';
import 'package:paceon/features/sync/local_store.dart';
import 'package:sqflite_common_ffi/sqflite_ffi.dart';

class FakeUser extends UserIdNotifier {
  @override
  String? build() => 'me';
}

class FakeMapType extends MapTypeNotifier {
  @override
  Future<MapType> build() async => MapType.street;
  @override
  Future<void> choose(MapType type) async => state = AsyncData(type);
}

class FakeAuth implements AuthService {
  final calls = <String>[];
  @override
  Future<void> signUp(String email, String password) async => calls.add('signUp $email');
  @override
  dynamic noSuchMethod(Invocation i) => super.noSuchMethod(i);
}

Widget host(Widget child, {Brightness b = Brightness.dark, FakeAuth? auth}) => ProviderScope(
  overrides: [if (auth != null) authServiceProvider.overrideWithValue(auth)],
  child: MaterialApp(theme: buildTheme(b), home: child),
);

void main() {
  test('routing: every state leads to the right place', () {
    const me = AsyncData<Me?>(Me(profile: {'id': 'x'}, settings: {})),
        none = AsyncData<Me?>(null),
        loading = AsyncLoading<Me?>();
    String? go(String at, {bool signedIn = true, bool resetting = false, AsyncValue<Me?> m = me}) =>
        guard(at: at, signedIn: signedIn, resetting: resetting, me: m);
    expect(go('/home', signedIn: false), '/welcome');
    expect(go('/settings/delete', signedIn: false), '/welcome');
    expect(go('/sign-in', signedIn: false), isNull);
    expect(go('/welcome', m: loading), '/loading');
    expect(go('/home', m: none), '/create-profile');
    expect(go('/create-profile', m: none), isNull);
    expect(go('/verify'), '/home');
    expect(go('/home'), isNull);
    expect(go('/verify-reset', resetting: true), '/new-password');
    expect(go('/new-password', resetting: true, m: loading), isNull);
  });

  test('units and formats', () {
    const m = Units(), i = Units(imperial: true);
    expect(m.distance(9999), '9.99', reason: 'never rounds up to a distance not covered');
    expect(i.distance(1609.344), '1.00');
    expect(m.pace(1000 / 300), '5:00');
    expect(i.pace(1609.344 / 480), '8:00');
    expect(m.pace(0), '--:--');
    expect(m.speed(10), '36.0');
    expect(i.climb(100), '328');
    expect(formatDuration(59.9), '0:59');
    expect(formatDuration(3661), '1:01:01');
    expect(formatLongDuration(3 * 3600 + 300), '3h 05m');
    final now = DateTime(2026, 3, 1, 0, 30);
    expect(formatWhen(DateTime(2026, 2, 28, 23, 50), now: now), startsWith('Yesterday'));
  });

  test('every map type has a complete style', () {
    for (final t in MapType.values) {
      final style = jsonDecode(File(t.style(dark: false)).readAsStringSync()) as Map<String, dynamic>;
      final sources = style['sources'] as Map, layers = (style['layers'] as List).cast<Map>();
      final ids = {for (final l in layers) l['id']};
      expect(ids.length, layers.length, reason: '${t.name}: layer ids are unique');
      expect(ids, containsAll(['road_minor', 'road_motorway', 'label_town']), reason: t.name);
      for (final l in layers) {
        if (l['type'] != 'background') expect(sources, contains(l['source']), reason: '${t.name}: ${l['id']}');
      }
      expect(t.credit, contains('OpenStreetMap'));
    }
  });

  test('the map type is remembered on the phone', () async {
    sqfliteFfiInit();
    final store = await LocalStore.open(databaseFactoryFfiNoIsolate, inMemoryDatabasePath);
    addTearDown(store.db.close);
    ProviderContainer open() {
      final c = ProviderContainer(overrides: [storeProvider.overrideWithValue(store)]);
      addTearDown(c.dispose);
      return c;
    }

    final first = open();
    expect(await first.read(mapTypeProvider.future), MapType.street);
    await first.read(mapTypeProvider.notifier).choose(MapType.satellite);
    expect(await open().read(mapTypeProvider.future), MapType.satellite);
    await store.put('map_type', 'gone');
    expect(await open().read(mapTypeProvider.future), MapType.street, reason: 'unknown values are ignored');
  });

  testWidgets('choosing a map type applies it and closes the sheet', (t) async {
    await t.pumpWidget(
      ProviderScope(
        overrides: [mapTypeProvider.overrideWith(FakeMapType.new)],
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: Scaffold(
            body: Consumer(
              builder: (context, ref, _) => TextButton(
                onPressed: () => showMapTypes(context),
                child: Text('now ${ref.watch(mapTypeProvider).value?.name}'),
              ),
            ),
          ),
        ),
      ),
    );
    await t.pump();
    await t.tap(find.text('now street'));
    await t.pumpAndSettle();
    await t.tap(find.text('Satellite'));
    await t.pumpAndSettle();
    expect(find.text('now satellite'), findsOneWidget);
    expect(find.byType(MapTypeSheet), findsNothing);
  });

  test('a recording without a usable GPS signal always says so', () {
    expect(gpsWarning(Signal.good, hasRoute: false), isNull);
    expect(gpsWarning(Signal.fair, hasRoute: true), isNull);
    for (final s in [Signal.weak, Signal.searching]) {
      expect(gpsWarning(s, hasRoute: false), contains('not being recorded yet'));
      expect(gpsWarning(s, hasRoute: true), contains('signal is lost'));
    }
  });

  testWidgets('a missing route explains itself', (t) async {
    await t.pumpWidget(
      host(
        const RoutePreview(polylines: [], color: Colors.green, empty: 'No route: GPS never got a precise position.'),
      ),
    );
    expect(find.textContaining('never got a precise position'), findsOneWidget);
  });

  testWidgets('a card shows the route and counts the photos, which stay inside the activity', (t) async {
    final a = Activity.fromJson({
      'id': 'a', 'user_id': 'u', 'sport': 'run', 'title': 'Hills', 'started_at': '2026-01-01T06:00:00Z',
      'duration_s': 600, 'elapsed_s': 600, 'distance_m': 2000, 'avg_speed_mps': 3, 'max_speed_mps': 4,
      'updated_at': '2026-01-01T06:00:00Z', 'display_name': 'Ann', 'public_polylines': [r'_p~iF~ps|U_ulLnnqC'],
      'photos': ['u/a/1.jpg', 'u/a/2.jpg'], //
    });
    await t.pumpWidget(
      ProviderScope(
        overrides: [unitsProvider.overrideWithValue(const Units()), userIdProvider.overrideWith(FakeUser.new)],
        child: MaterialApp(
          theme: buildTheme(Brightness.light),
          home: Scaffold(body: SingleChildScrollView(child: ActivityCard(a))),
        ),
      ),
    );
    expect(find.byType(RoutePreview), findsOneWidget);
    expect(find.byType(PhotoStrip), findsNothing);
    expect(find.widgetWithText(TextButton, '2'), findsOneWidget);
  });

  testWidgets('your own card shows the whole route, or says why there is none', (t) async {
    Future<void> show(List<String> exact) async {
      final a = Activity.fromJson({
        'id': 'a${exact.length}',
        'user_id': 'me',
        'sport': 'run',
        'title': 'Short',
        'started_at': '2026-01-01T06:00:00Z',
        'duration_s': 60, 'elapsed_s': 60, 'distance_m': 200, 'avg_speed_mps': 3, 'max_speed_mps': 4,
        'updated_at': '2026-01-01T06:00:00Z', 'display_name': 'Me', 'public_polylines': <String>[], //
      });
      await t.pumpWidget(
        ProviderScope(
          key: UniqueKey(),
          overrides: [
            unitsProvider.overrideWithValue(const Units()),
            userIdProvider.overrideWith(FakeUser.new),
            exactRouteProvider.overrideWith((ref, id) async => exact),
          ],
          child: MaterialApp(
            theme: buildTheme(Brightness.light),
            home: Scaffold(body: SingleChildScrollView(child: ActivityCard(a))),
          ),
        ),
      );
      await t.pump();
    }

    await show([r'_p~iF~ps|U_ulLnnqC']);
    expect(t.widget<RoutePreview>(find.byType(RoutePreview)).polylines, hasLength(1), reason: 'all of it was hidden');
    await show([]);
    expect(find.text(noRouteText), findsOneWidget);
  });

  test('zoom buttons match what the camera can do', () {
    expect(zoomSteps(0.6, 8), [0.6, 1, 2]);
    expect(zoomSteps(1, 4), [1, 2]);
    expect(zoomSteps(1, 1), [1]);
  });

  testWidgets('camera controls work on a small phone and wait for the camera', (t) async {
    t.view
      ..physicalSize = const Size(320, 568)
      ..devicePixelRatio = 1;
    addTearDown(t.view.reset);
    final did = <String>[];
    Widget controls({required bool ready}) => MaterialApp(
      theme: buildTheme(Brightness.dark),
      home: Scaffold(
        body: CameraControls(
          ready: ready,
          flash: FlashMode.auto,
          zooms: const [0.6, 1, 2],
          zoom: 1,
          count: '3/8',
          note: 'Pinned on your route',
          onDone: () => did.add('done'),
          onFlash: () => did.add('flash'),
          onZoom: (z) => did.add('zoom $z'),
          onShutter: () => did.add('shoot'),
          onFlip: () => did.add('flip'),
        ),
      ),
    );
    await t.pumpWidget(controls(ready: false));
    await t.tap(find.bySemanticsLabel('Take photo'));
    expect(did, isEmpty);
    await t.pumpWidget(controls(ready: true));
    await t.tap(find.bySemanticsLabel('Take photo'));
    await t.tap(find.text('2'));
    await t.tap(find.byTooltip('Flash automatic'));
    await t.tap(find.byTooltip('Switch camera'));
    await t.tap(find.text('Done'));
    expect(did, ['shoot', 'zoom 2.0', 'flash', 'flip', 'done']);
    expect(find.text('1×'), findsOneWidget);
    await expectLater(t, meetsGuideline(androidTapTargetGuideline));
    await t.pumpAndSettle();
  });

  test('chart steps are round', () {
    expect(
      [
        for (final s in [0.0, 0.7, 4.0, 9.0, 37.0, 420.0]) niceInterval(s),
      ],
      [1, 0.2, 1, 5, 10, 200],
    );
  });

  test('pace steps are whole minutes and seconds', () {
    expect(
      [
        for (final s in [12.0, 70.0, 400.0, 900.0]) paceInterval(s),
      ],
      [5, 30, 120, 300],
    );
  });

  testWidgets('sign-up validates before sending', (t) async {
    final auth = FakeAuth();
    await t.pumpWidget(host(const SignUpScreen(), auth: auth));
    await t.enterText(find.byType(TextFormField).first, 'not-an-email');
    await t.enterText(find.byType(TextFormField).last, 'short');
    await t.tap(find.text('Create account').last);
    await t.pump();
    expect(find.textContaining('Enter an email address'), findsOneWidget);
    expect(find.text('Use at least 8 characters with letters and numbers'), findsOneWidget);
    expect(auth.calls, isEmpty);
  });

  testWidgets('a failing button reports the problem and can be used again', (t) async {
    var n = 0;
    await t.pumpWidget(
      host(
        Scaffold(
          body: ActionButton(
            'Go',
            onPressed: () async {
              n++;
              throw Exception('SocketException');
            },
          ),
        ),
      ),
    );
    await t.tap(find.text('Go'));
    await t.pump();
    expect(find.textContaining('could not be reached'), findsOneWidget);
    await t.tap(find.text('Go'));
    await t.pump();
    expect(n, 2);
  });

  testWidgets('paged list: loads pages, then shows errors with a retry', (t) async {
    var fail = true;
    await t.pumpWidget(
      host(
        Scaffold(
          body: PagedList<int>(
            pageSize: 20,
            load: (l) async =>
                fail ? throw Exception('boom') : [for (var i = l.length; i < l.length + 20 && i < 45; i++) i],
            itemBuilder: (_, i) => SizedBox(height: 60, child: Text('item $i')),
            empty: const Text('empty'),
          ),
        ),
      ),
    );
    await t.pump();
    expect(find.text('This did not load'), findsOneWidget);
    fail = false;
    await t.tap(find.text('Try again'));
    await t.pumpAndSettle();
    await t.scrollUntilVisible(find.text('item 44'), 400, scrollable: find.byType(Scrollable).first);
    expect(find.text('item 44'), findsOneWidget);
  });

  testWidgets('the navigation bar stays a bar and leaves room for the screen', (t) async {
    final went = <int>[];
    await t.pumpWidget(
      host(
        Scaffold(
          body: const Placeholder(),
          bottomNavigationBar: NavBar(current: 0, onSelect: went.add, onRecord: () => went.add(-1)),
        ),
      ),
    );
    expect(t.getSize(find.byType(NavBar)).height, lessThan(90));
    await t.tap(find.text('Progress'));
    await t.tap(find.bySemanticsLabel('Record an activity'));
    expect(went, [2, -1]);

    // A screen reader activates the control itself, not a point on the screen.
    final handle = t.ensureSemantics();
    went.clear();
    for (final label in ['Home', 'Explore', 'Record an activity', 'Progress', 'Profile']) {
      t.semantics.tap(find.semantics.byLabel(label));
    }
    await t.pump();
    expect(went, [0, 1, -1, 2, 3]);
    handle.dispose();
  });

  for (final b in Brightness.values) {
    testWidgets('live figures fit a small phone with large text (${b.name})', (t) async {
      t.view
        ..physicalSize = const Size(320, 640)
        ..devicePixelRatio = 1;
      addTearDown(t.view.reset);
      const t0 = 1766500000000;
      final e = TrackEngine(Sport.run)..start(t0);
      for (var s = 0; s <= 40000; s += 20) {
        e.onFix(
          Fix(timeMs: t0 + s * 1000, lat: 0, lng: s * 2.9 / 111195, accuracy: 5, speed: 2.9, altitude: 1600),
          t0 + s * 1000,
        );
      }
      await t.pumpWidget(
        host(
          b: b,
          MediaQuery(
            data: const MediaQueryData(size: Size(320, 640), textScaler: TextScaler.linear(1.6)),
            child: Scaffold(
              body: SingleChildScrollView(
                child: LiveStats(engine: e, now: t0 + 40000000, units: const Units()),
              ),
            ),
          ),
        ),
      );
      expect(t.takeException(), isNull);
      expect(find.textContaining('116.00', findRichText: true), findsOneWidget);
      expect(find.textContaining('11:06:40', findRichText: true), findsOneWidget);
    });

    testWidgets('text contrast and touch targets (${b.name})', (t) async {
      final handle = t.ensureSemantics();
      await t.pumpWidget(host(b: b, const SignInScreen(), auth: FakeAuth()));
      await expectLater(t, meetsGuideline(textContrastGuideline));
      await expectLater(t, meetsGuideline(androidTapTargetGuideline));
      await expectLater(t, meetsGuideline(labeledTapTargetGuideline));
      handle.dispose();
    });
  }
}
