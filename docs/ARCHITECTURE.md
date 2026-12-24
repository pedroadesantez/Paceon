# Paceon architecture

Paceon is an offline-first GPS activity tracker with a social layer. The phone owns a
recording until it has been saved on the server; the server owns everything other people see.

## Layout

    app/                 Flutter app (Android + iOS)
      lib/core/          config, theme, database, formatting, shared widgets
      lib/features/*/    one folder per feature: data, state, screens
    supabase/migrations/ schema, RLS and functions; recreates the backend from nothing
    supabase/functions/  Edge Functions (only work that needs the service role)
    supabase/tests/      database, privacy and policy tests (PGlite + PostGIS, no Docker)
    docs/                architecture, design system, deployment, privacy

## Decisions

1. **The server computes the statistics.** The app uploads accepted GPS points through
   `sync_activity`. PostgreSQL recomputes distance, speed, climb, splits and best efforts.
   Clients have no INSERT on `activities`, so rankings cannot be fed typed-in numbers.
2. **Private location is a different table, not a hidden column.** RLS filters rows, not
   columns. Exact points and routes live in owner-only `activity_gps_points` and
   `activity_tracks`. `activities` only ever holds the privacy-trimmed route.
3. **The hidden start/end circle is off-centre.** A circle centred on a home gives the home
   away. The offset is derived from a per-user secret, so averaging many runs does not help.
4. **The phone generates activity ids.** Retrying an upload returns the saved activity rather
   than making a second one. Deleted ids leave a tombstone so a late retry cannot revive them.
5. **Signal gaps are not bridged.** After a pause or a long loss of signal a new segment
   starts, and the straight line between segments never counts as distance.
6. **geolocator with an Android foreground service** does background recording. The common
   alternative, flutter_background_geolocation, needs a paid licence for Android releases.
7. **sqflite for local storage**: every accepted point is written as it arrives.
8. **Email codes, not links**, for verification and password reset. They work on any device
   and need no web domain.
9. **Feed cards draw the route themselves.** A live map per card would stutter and burn tile
   quota. Detail screens use a real MapLibre map.
10. **Challenge and leaderboard totals are queried, never incremented**, so an activity
    cannot be counted twice and a deletion corrects them.

## Eligibility for rankings

An activity ranks only if it has a GPS track of at least 100 m, plausible speeds for its
sport, no mock-location flag and no time overlap with another of the athlete's activities.
Global boards use public activities of public accounts. Friends boards and challenges also
use followers-only activities. Private activities never count.

## Platform limits

- **Force stop** (Android) or **swiping the app away** (iOS) ends recording. Points up to that
  moment are on disk and the app offers to recover the activity on next launch.
- **Reboot**: recording does not restart by itself; the activity is recoverable.
- **Some Android vendors** (Xiaomi, Huawei, Tecno, Infinix, Samsung) kill background services
  unless the app is exempt from battery optimisation.
- **GPS altitude is noisy**, so climb is smoothed and approximate without a barometer. Short stretches
  that jump more than 50 m away are dropped, by the same rule in the app and in PostgreSQL.
- **Hand-drawn routes use straight lines** between taps. Snapping to paths needs a routing server.
- **Notifications are in-app** (Supabase Realtime). Push needs Firebase and Apple credentials.

## Roadmap

1. Foundation: docs, schema, policies, database tests, Flutter project, design system
2. Authentication and profile creation
3. GPS engine, offline storage, recovery
4. Activities: sync, history, detail, editing
5. Social: follow, feed, kudos, comments, notifications, messages
6. Challenges, leaderboards, achievements, analytics, routes, communities, events
7. Security review, device testing, builds, documentation
