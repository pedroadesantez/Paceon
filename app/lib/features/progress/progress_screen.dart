import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:go_router/go_router.dart';
import 'package:intl/intl.dart';
import 'package:material_ui/material_ui.dart';

import '../../core/format.dart';
import '../../core/providers.dart';
import '../../core/sport.dart';
import '../../core/theme.dart';
import '../../core/widgets/charts.dart';
import '../../core/widgets/ui.dart';
import 'goal_sheet.dart';
import 'progress_repository.dart';

class ProgressScreen extends ConsumerStatefulWidget {
  const ProgressScreen({super.key});
  @override
  ConsumerState<ProgressScreen> createState() => _ProgressState();
}

class _ProgressState extends ConsumerState<ProgressScreen> {
  Period? _period = Period.month;
  DateTimeRange? _custom;
  Sport? _sport;

  ProgressQuery get _query {
    final n = DateTime.now();
    if (_period != null) {
      return (
        from: _period!.start(n),
        to: DateTime(n.year, n.month, n.day + 1),
        bucket: _period!.bucket,
        sport: _sport,
      );
    }
    final e = _custom!.end, days = _custom!.duration.inDays;
    return (
      from: _custom!.start,
      to: DateTime(e.year, e.month, e.day + 1),
      bucket: days <= 31 ? 'day' : (days <= 190 ? 'week' : 'month'),
      sport: _sport,
    );
  }

  Future<void> _pickDates() async {
    final r = await showDateRangePicker(
      context: context,
      firstDate: DateTime(2015),
      lastDate: DateTime.now(),
      initialDateRange: _custom,
    );
    if (r != null) {
      setState(() {
        _custom = r;
        _period = null;
      });
    }
  }

  @override
  Widget build(BuildContext context) {
    final q = _query, u = ref.watch(unitsProvider);
    return Scaffold(
      appBar: AppBar(
        title: const Text('Progress'),
        actions: [
          IconButton(
            tooltip: 'Achievements',
            onPressed: () => context.push('/achievements'),
            icon: const Icon(Icons.military_tech_outlined),
          ),
          IconButton(
            tooltip: 'Activity history',
            onPressed: () => context.push('/history'),
            icon: const Icon(Icons.history_rounded),
          ),
        ],
      ),
      body: RefreshIndicator(
        onRefresh: () async {
          ref.read(activityRevision.notifier).bump();
          await ref.read(progressProvider(q).future);
        },
        child: ListView(
          padding: const EdgeInsets.only(bottom: 32),
          children: [
            SingleChildScrollView(
              scrollDirection: Axis.horizontal,
              padding: const EdgeInsets.fromLTRB(16, 4, 16, 0),
              child: Row(
                children: [
                  for (final p in Period.values)
                    Padding(
                      padding: const EdgeInsets.only(right: 8),
                      child: ChoiceChip(
                        label: Text(p.label),
                        selected: p == _period,
                        onSelected: (_) => setState(() => _period = p),
                      ),
                    ),
                  ChoiceChip(
                    label: Text(
                      _period == null
                          ? '${DateFormat('d MMM').format(_custom!.start)} to ${DateFormat('d MMM').format(_custom!.end)}'
                          : 'Choose dates',
                    ),
                    selected: _period == null,
                    onSelected: (_) => _pickDates(),
                  ),
                ],
              ),
            ),
            SportFilter(value: _sport, onChanged: (s) => setState(() => _sport = s)),
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 16),
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.stretch,
                children: [
                  AsyncView(
                    ref.watch(progressProvider(q)),
                    onRetry: () => ref.invalidate(progressProvider(q)),
                    loading: const Column(
                      children: [
                        SizedBox(height: 8),
                        Skeleton(height: 130),
                        SizedBox(height: 16),
                        Skeleton(height: 250, radius: 14),
                      ],
                    ),
                    builder: (d) => d.now.activities == 0 && d.before.activities == 0
                        ? Notice(
                            icon: Icons.insights_rounded,
                            title: 'No activities in this period',
                            body: 'Record one, or choose a longer period.',
                            action: 'Record an activity',
                            onAction: () => context.push('/record'),
                          )
                        : _Charts(d, q, u),
                  ),
                  const GoalSection(),
                  RecordsSection(key: ValueKey(_sport), sport: _sport ?? Sport.run),
                ],
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Charts extends StatelessWidget {
  const _Charts(this.d, this.q, this.u);
  final ProgressData d;
  final ProgressQuery q;
  final Units u;

  String _label(DateTime t) => DateFormat(q.bucket == 'month' ? 'MMM' : 'd MMM').format(t);

  @override
  Widget build(BuildContext context) {
    final c = context.colors, color = c.chart(q.sport ?? Sport.run), now = d.now, before = d.before;
    final per = q.bucket == 'day' ? 'day' : (q.bucket == 'week' ? 'week' : 'month');
    final delta = now.distance - before.distance;
    final moving = [
      for (final (i, b) in d.series.indexed)
        if (b.distance >= 100 && b.duration > 0) (x: i.toDouble(), y: b.distance / b.duration),
    ];
    final foot = q.sport?.usesPace ?? true;
    double effort(double mps) => foot ? u.distanceUnit / mps : mps * 3600 / u.distanceUnit;
    String effortText(double v) =>
        foot ? '${formatDuration(v)} ${u.paceLabel}' : '${v.toStringAsFixed(1)} ${u.speedLabel}';
    return Column(
      crossAxisAlignment: CrossAxisAlignment.stretch,
      children: [
        const SizedBox(height: 8),
        Row(
          crossAxisAlignment: CrossAxisAlignment.end,
          children: [
            CountUp(
              now.distance,
              format: (v) => u.distance(v, digits: 1),
              style: display(72, color: c.ink),
            ),
            Padding(
              padding: const EdgeInsets.only(left: 6, bottom: 10),
              child: Text(
                u.distanceLabel,
                style: display(28, color: c.muted, weight: FontWeight.w600),
              ),
            ),
          ],
        ),
        const SizedBox(height: 6),
        Row(
          children: [
            Icon(delta >= 0 ? Icons.trending_up_rounded : Icons.trending_down_rounded, size: 18, color: c.muted),
            const SizedBox(width: 6),
            Expanded(
              child: Text(
                before.activities == 0
                    ? 'Nothing recorded in the period before'
                    : '${u.distanceWithUnit(delta.abs(), digits: 1)} ${delta >= 0 ? 'more' : 'less'} than the period before (${u.distanceWithUnit(before.distance, digits: 1)})',
                style: context.text.bodyMedium!.copyWith(color: c.muted),
              ),
            ),
          ],
        ),
        const SizedBox(height: 20),
        LayoutBuilder(
          builder: (_, box) => Wrap(
            runSpacing: 18,
            children: [
              for (final s in [
                Stat('Activities', '${now.activities}'),
                Stat('Active time', formatLongDuration(now.duration)),
                Stat('Climb', u.climb(now.climb), unit: u.climbLabel),
                // Averaging a walk with a ride says nothing, so these need one sport.
                if (q.sport != null) ...[
                  Stat('Avg pace', u.pace(now.speed), unit: u.paceLabel),
                  Stat('Avg speed', u.speed(now.speed), unit: u.speedLabel),
                ] else
                  Stat(
                    'Per activity',
                    now.activities == 0 ? '--' : u.distance(now.distance / now.activities, digits: 1),
                    unit: u.distanceLabel,
                  ),
                Stat('Active days', '${now.days}'),
              ])
                SizedBox(width: box.maxWidth / 3, child: s),
            ],
          ),
        ),
        const SizedBox(height: 24),
        ChartPanel(
          title: 'Distance per $per (${u.distanceLabel})',
          columns: ('Starting', 'Distance'),
          points: _points((b) => b.distance / u.distanceUnit, (b) => u.distanceWithUnit(b.distance)),
          chart: ColumnChart(
            color: color,
            axis: (v) => v % 1 == 0 ? NumberFormat.decimalPattern().format(v) : v.toStringAsFixed(1),
            points: _points((b) => b.distance / u.distanceUnit, (b) => u.distanceWithUnit(b.distance)),
          ),
        ),
        const SizedBox(height: 12),
        ChartPanel(
          title: 'Activities per $per',
          columns: ('Starting', 'Activities'),
          points: _points((b) => b.activities.toDouble(), (b) => '${b.activities}'),
          chart: ColumnChart(
            color: color,
            whole: true,
            axis: (v) => '${v.round()}',
            points: _points((b) => b.activities.toDouble(), (b) => '${b.activities}'),
          ),
        ),
        if (q.sport != null && moving.length >= 2) ...[
          const SizedBox(height: 12),
          ChartPanel(
            title: foot ? 'Average pace (${u.paceLabel}), faster is higher' : 'Average speed (${u.speedLabel})',
            columns: ('Starting', foot ? 'Pace' : 'Speed'),
            points: [
              for (final m in moving)
                (label: _label(d.series[m.x.toInt()].start), detail: effortText(effort(m.y)), value: m.y),
            ],
            chart: TrendChart(
              color: color,
              inverted: foot,
              yInterval: foot ? paceInterval : null,
              spots: [for (final m in moving) (x: m.x, y: effort(m.y))],
              yAxis: (v) => foot ? formatDuration(v) : v.toStringAsFixed(0),
              xInterval: 1,
              xAxis: (v) {
                final every = (d.series.length / 6).ceil();
                return v % every == 0 && v < d.series.length ? _label(d.series[v.toInt()].start) : '';
              },
              tooltip: (x, y) => '${_label(d.series[x.toInt()].start)}\n${effortText(y)}',
            ),
          ),
        ],
        if (q.sport == null && d.shares.length > 1) ...[const SectionTitle('By sport'), _Shares(d.shares, u)],
      ],
    );
  }

  List<ChartPoint> _points(double Function(Bucket) value, String Function(Bucket) detail) => [
    for (final b in d.series) (label: _label(b.start), detail: detail(b), value: value(b)),
  ];
}

class _Shares extends StatelessWidget {
  const _Shares(this.shares, this.u);
  final List<SportShare> shares;
  final Units u;

  @override
  Widget build(BuildContext context) {
    final top = shares.fold(1.0, (m, s) => s.distance > m ? s.distance : m);
    return Column(
      children: [
        for (final s in shares)
          MergeSemantics(
            child: Padding(
              padding: const EdgeInsets.symmetric(vertical: 6),
              child: Row(
                children: [
                  Icon(sportIcon(s.sport), size: 20, color: context.colors.muted),
                  const SizedBox(width: 8),
                  SizedBox(width: 44, child: Text(s.sport.label, style: context.text.titleSmall)),
                  Expanded(
                    child: FractionallySizedBox(
                      alignment: Alignment.centerLeft,
                      widthFactor: (s.distance / top).clamp(.01, 1),
                      child: Container(
                        height: 16,
                        decoration: BoxDecoration(
                          color: context.colors.chart(s.sport),
                          borderRadius: const BorderRadius.horizontal(right: Radius.circular(4)),
                        ),
                      ),
                    ),
                  ),
                  SizedBox(
                    width: 88,
                    child: Text(
                      u.distanceWithUnit(s.distance, digits: 1),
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

class RecordsSection extends ConsumerStatefulWidget {
  const RecordsSection({super.key, required this.sport});
  final Sport sport;
  @override
  ConsumerState<RecordsSection> createState() => _RecordsState();
}

class _RecordsState extends ConsumerState<RecordsSection> {
  late Sport _sport = widget.sport;

  @override
  Widget build(BuildContext context) {
    final u = ref.watch(unitsProvider);
    String name(String k) => switch (k) {
      'longest_distance' => 'Longest distance',
      'longest_duration' => 'Longest time',
      'most_climb' => 'Most climb',
      'fastest_21097' => 'Fastest half marathon',
      'fastest_42195' => 'Fastest marathon',
      _ => 'Fastest ${int.parse(k.split('_').last) ~/ 1000} km',
    };
    String value(PersonalRecord r) => switch (r.kind) {
      'longest_distance' => u.distanceWithUnit(r.value),
      'most_climb' => '${u.climb(r.value)} ${u.climbLabel}',
      _ => formatDuration(r.value),
    };
    return Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        const SectionTitle('Personal records'),
        Wrap(
          spacing: 8,
          children: [
            for (final s in Sport.values)
              ChoiceChip(label: Text(s.label), selected: s == _sport, onSelected: (_) => setState(() => _sport = s)),
          ],
        ),
        const SizedBox(height: 8),
        AsyncView(
          ref.watch(recordsProvider(_sport)),
          onRetry: () => ref.invalidate(recordsProvider(_sport)),
          loading: const Skeleton(height: 160, radius: 14),
          builder: (list) => list.isEmpty
              ? Padding(
                  padding: const EdgeInsets.symmetric(vertical: 16),
                  child: Text(
                    'No ${_sport.label.toLowerCase()} records yet. They come from activities with a valid GPS track.',
                    style: context.text.bodyMedium!.copyWith(color: context.colors.muted),
                  ),
                )
              : Column(
                  children: [
                    for (final r in list)
                      ListTile(
                        contentPadding: EdgeInsets.zero,
                        title: Text(name(r.kind)),
                        subtitle: Text(DateFormat('d MMM y').format(r.at.toLocal())),
                        trailing: Text(value(r), style: display(24, color: context.colors.ink)),
                        onTap: () => context.push('/activity/${r.activityId}'),
                      ),
                  ],
                ),
        ),
      ],
    );
  }
}
