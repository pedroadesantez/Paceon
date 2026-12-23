import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/db.dart';
import '../../core/providers.dart';
import '../../core/sport.dart';

enum Period {
  week('7 days', 'day'),
  month('30 days', 'day'),
  quarter('12 weeks', 'week'),
  year('12 months', 'month');

  const Period(this.label, this.bucket);
  final String label, bucket;

  DateTime start(DateTime now) => switch (this) {
    week => DateTime(now.year, now.month, now.day - 6),
    month => DateTime(now.year, now.month, now.day - 29),
    quarter => DateTime(now.year, now.month, now.day - now.weekday + 1 - 77),
    year => DateTime(now.year, now.month - 11),
  };
}

/// [from] inclusive, [to] exclusive, local midnights.
typedef ProgressQuery = ({DateTime from, DateTime to, String bucket, Sport? sport});
typedef Totals = ({int activities, double distance, int duration, double climb, double speed, int days});
typedef Bucket = ({DateTime start, int activities, double distance, int duration, double climb});
typedef SportShare = ({Sport sport, int activities, double distance});
typedef ProgressData = ({Totals now, Totals before, List<Bucket> series, List<SportShare> shares});
typedef Goal = ({String id, String metric, String period, Sport? sport, double target, double value});
typedef PersonalRecord = ({String kind, double value, String activityId, DateTime at});

Map<String, dynamic> _range(DateTime from, DateTime to) => {
  'p_from': from.toUtc().toIso8601String(),
  'p_to': to.toUtc().toIso8601String(),
};

final progressProvider = FutureProvider.autoDispose.family<ProgressData, ProgressQuery>((ref, q) async {
  ref.watch(activityRevision);
  final db = ref.watch(supabaseProvider);
  Future<Totals> totals(DateTime from, DateTime to) async {
    final r = (await db.rows('progress_summary', {..._range(from, to), 'p_sport': q.sport?.name}))[0];
    return (
      activities: r['activities'] as int,
      distance: (r['distance_m'] as num).toDouble(),
      duration: (r['duration_s'] as num).toInt(),
      climb: (r['elevation_gain_m'] as num).toDouble(),
      speed: (r['avg_speed_mps'] as num).toDouble(),
      days: r['active_days'] as int,
    );
  }

  final (now, before, series, shares) = await (
    totals(q.from, q.to),
    totals(q.from.subtract(q.to.difference(q.from)), q.from),
    db.rows('progress_series', {..._range(q.from, q.to), 'p_bucket': q.bucket, 'p_sport': q.sport?.name}),
    db.rows('sport_distribution', _range(q.from, q.to)),
  ).wait;
  return (
    now: now,
    before: before,
    series: [
      for (final r in series)
        (
          start: DateTime.parse(r['bucket']),
          activities: r['activities'] as int,
          distance: (r['distance_m'] as num).toDouble(),
          duration: (r['duration_s'] as num).toInt(),
          climb: (r['elevation_gain_m'] as num).toDouble(),
        ),
    ],
    shares: [
      for (final r in shares)
        (
          sport: Sport.parse(r['sport']),
          activities: r['activities'] as int,
          distance: (r['distance_m'] as num).toDouble(),
        ),
    ],
  );
});

final goalsProvider = FutureProvider.autoDispose<List<Goal>>((ref) async {
  ref.watch(activityRevision);
  return [
    for (final r in await ref.watch(supabaseProvider).rows('goal_progress'))
      (
        id: r['id'] as String,
        metric: r['metric'] as String,
        period: r['period'] as String,
        sport: r['sport'] == null ? null : Sport.parse(r['sport']),
        target: (r['target'] as num).toDouble(),
        value: (r['value'] as num).toDouble(),
      ),
  ];
});

final recordsProvider = FutureProvider.autoDispose.family<List<PersonalRecord>, Sport>((ref, sport) async {
  ref.watch(activityRevision);
  return [
    for (final r in await ref.watch(supabaseProvider).rows('personal_records', {'p_sport': sport.name}))
      (
        kind: r['record'] as String,
        value: (r['value'] as num).toDouble(),
        activityId: r['activity_id'] as String,
        at: DateTime.parse(r['achieved_at']),
      ),
  ];
});
