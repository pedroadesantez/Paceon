import 'package:fl_chart/fl_chart.dart';
import 'package:material_ui/material_ui.dart';

import '../theme.dart';

typedef ChartPoint = ({String label, String detail, double value});

FlTitlesData _titles(
  BuildContext context, {
  required double interval,
  required String Function(double) y,
  required Widget Function(double) x,
  double? xInterval,
}) => FlTitlesData(
  topTitles: const AxisTitles(),
  rightTitles: const AxisTitles(),
  leftTitles: AxisTitles(
    sideTitles: SideTitles(
      showTitles: true,
      reservedSize: 44,
      interval: interval,
      getTitlesWidget: (v, meta) => v == meta.max && v % interval != 0
          ? const SizedBox.shrink()
          : Text(y(v), style: context.text.labelSmall, maxLines: 1),
    ),
  ),
  bottomTitles: AxisTitles(
    sideTitles: SideTitles(
      showTitles: true,
      reservedSize: 26,
      interval: xInterval,
      getTitlesWidget: (v, meta) {
        // The end of the data is labelled too unless it falls on a step, and would then overlap it.
        final off = xInterval == null ? 0 : (v / xInterval - (v / xInterval).round()).abs();
        return v == meta.max && off > 1e-6 ? const SizedBox.shrink() : x(v);
      },
    ),
  ),
);

FlGridData _grid(BuildContext context, double interval) => FlGridData(
  drawVerticalLine: false,
  horizontalInterval: interval,
  getDrawingHorizontalLine: (_) => FlLine(color: context.colors.line, strokeWidth: 1),
);

/// Round axis steps: 1, 2, 5, 10, 20, 50 ...
double niceInterval(double span, {int steps = 4}) {
  if (span <= 0) return 1;
  final raw = span / steps;
  var unit = 1.0;
  while (unit > raw) {
    unit /= 10;
  }
  while (unit * 10 <= raw) {
    unit *= 10;
  }
  return unit * (raw / unit <= 1 ? 1 : (raw / unit <= 2 ? 2 : (raw / unit <= 5 ? 5 : 10)));
}

/// Round steps for an axis of minutes and seconds.
double paceInterval(double span) =>
    const [5.0, 10.0, 15.0, 30.0, 60.0, 120.0, 300.0, 600.0].firstWhere((s) => s * 4 >= span, orElse: () => 1200);

/// A chart with a title and a switch to the same numbers as a table.
class ChartPanel extends StatefulWidget {
  const ChartPanel({
    super.key,
    required this.title,
    required this.points,
    required this.chart,
    this.columns = const ('Period', 'Value'),
  });
  final String title;
  final List<ChartPoint> points;
  final Widget chart;
  final (String, String) columns;
  @override
  State<ChartPanel> createState() => _ChartPanelState();
}

class _ChartPanelState extends State<ChartPanel> {
  bool _table = false;

  @override
  Widget build(BuildContext context) => Container(
    padding: const EdgeInsets.fromLTRB(16, 8, 12, 12),
    decoration: BoxDecoration(
      color: context.colors.surface,
      borderRadius: BorderRadius.circular(14),
      border: Border.all(color: context.colors.line),
    ),
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Expanded(child: Text(widget.title, style: context.text.titleMedium)),
            IconButton(
              tooltip: _table ? 'Show chart' : 'Show as table',
              color: context.colors.muted,
              onPressed: () => setState(() => _table = !_table),
              icon: Icon(_table ? Icons.bar_chart_rounded : Icons.table_rows_outlined, size: 20),
            ),
          ],
        ),
        SizedBox(
          height: 200,
          child: _table
              ? ListView(
                  primary: false,
                  children: [
                    _row(context, widget.columns.$1, widget.columns.$2, header: true),
                    for (final p in widget.points.reversed) _row(context, p.label, p.detail),
                  ],
                )
              : Padding(padding: const EdgeInsets.only(top: 8), child: widget.chart),
        ),
      ],
    ),
  );

  Widget _row(BuildContext context, String a, String b, {bool header = false}) {
    final style = header
        ? context.text.labelMedium
        : context.text.bodyMedium!.copyWith(fontFeatures: const [FontFeature.tabularFigures()]);
    return Padding(
      padding: const EdgeInsets.symmetric(vertical: 6, horizontal: 4),
      child: MergeSemantics(
        child: Row(
          children: [
            Expanded(child: Text(a, style: style)),
            Text(b, style: style),
          ],
        ),
      ),
    );
  }
}

class ColumnChart extends StatelessWidget {
  const ColumnChart({super.key, required this.points, required this.color, required this.axis, this.whole = false});

  /// Counts: no steps smaller than one.
  final bool whole;
  final List<ChartPoint> points;
  final Color color;
  final String Function(double) axis;

  @override
  Widget build(BuildContext context) {
    final top = points.fold(0.0, (m, p) => p.value > m ? p.value : m), step = niceInterval(top == 0 ? 4 : top);
    final interval = whole && step < 1 ? 1.0 : step;
    final every = (points.length / 6).ceil();
    return LayoutBuilder(
      builder: (context, box) => BarChart(
        duration: context.motion(250),
        BarChartData(
          maxY: ((top / interval).ceil().clamp(1, 1000)) * interval,
          borderData: FlBorderData(show: false),
          gridData: _grid(context, interval),
          titlesData: _titles(
            context,
            interval: interval,
            y: axis,
            x: (v) => v.toInt() % every == 0 && v < points.length
                ? Padding(
                    padding: const EdgeInsets.only(top: 6),
                    child: Text(points[v.toInt()].label, style: context.text.labelSmall),
                  )
                : const SizedBox.shrink(),
          ),
          barTouchData: BarTouchData(
            touchTooltipData: BarTouchTooltipData(
              getTooltipColor: (_) => context.colors.ink,
              fitInsideHorizontally: true,
              fitInsideVertically: true,
              getTooltipItem: (_, i, _, _) => BarTooltipItem(
                '${points[i].label}\n${points[i].detail}',
                context.text.labelLarge!.copyWith(color: context.colors.ground),
              ),
            ),
          ),
          barGroups: [
            for (var i = 0; i < points.length; i++)
              BarChartGroupData(
                x: i,
                barRods: [
                  BarChartRodData(
                    toY: points[i].value,
                    color: color,
                    width: ((box.maxWidth - 44) / points.length - 2).clamp(2, 24),
                    borderRadius: const BorderRadius.vertical(top: Radius.circular(4)),
                  ),
                ],
              ),
          ],
        ),
      ),
    );
  }
}

/// [spots] in data units. [inverted] puts small values on top, for pace.
class TrendChart extends StatelessWidget {
  const TrendChart({
    super.key,
    required this.spots,
    required this.color,
    required this.yAxis,
    required this.xAxis,
    required this.tooltip,
    this.inverted = false,
    this.dots = true,
    this.fill = false,
    this.xInterval,
    this.yInterval,
  });
  final List<({double x, double y})> spots;
  final Color color;
  final String Function(double) yAxis, xAxis;
  final String Function(double x, double y) tooltip;
  final bool inverted, dots, fill;
  final double? xInterval;
  final double Function(double span)? yInterval;

  @override
  Widget build(BuildContext context) {
    final ys = spots.map((s) => s.y), lo = ys.reduce((a, b) => a < b ? a : b), hi = ys.reduce((a, b) => a > b ? a : b);
    final span = hi - lo < 1e-6 ? (hi == 0 ? 1.0 : hi / 2) : hi - lo;
    final interval = yInterval?.call(span) ?? niceInterval(span, steps: 3);
    final min = (lo / interval).floor() * interval;
    var max = (hi / interval).ceil() * interval;
    if (max <= min) max = min + interval;
    final sign = inverted ? -1.0 : 1.0;
    return LineChart(
      duration: context.motion(250),
      LineChartData(
        minY: inverted ? -max : min,
        maxY: inverted ? -min : max,
        borderData: FlBorderData(show: false),
        gridData: _grid(context, interval),
        titlesData: _titles(
          context,
          interval: interval,
          y: (v) => yAxis(v * sign),
          xInterval: xInterval,
          x: (v) => Padding(
            padding: const EdgeInsets.only(top: 6),
            child: Text(xAxis(v), style: context.text.labelSmall),
          ),
        ),
        lineTouchData: LineTouchData(
          getTouchedSpotIndicator: (_, indexes) => [
            for (final _ in indexes)
              TouchedSpotIndicatorData(
                FlLine(color: context.colors.muted, strokeWidth: 1),
                FlDotData(
                  getDotPainter: (_, _, _, _) =>
                      FlDotCirclePainter(radius: 5, color: color, strokeWidth: 2, strokeColor: context.colors.surface),
                ),
              ),
          ],
          touchTooltipData: LineTouchTooltipData(
            getTooltipColor: (_) => context.colors.ink,
            fitInsideHorizontally: true,
            fitInsideVertically: true,
            getTooltipItems: (items) => [
              for (final s in items)
                LineTooltipItem(
                  tooltip(s.x, s.y * sign),
                  context.text.labelLarge!.copyWith(color: context.colors.ground),
                ),
            ],
          ),
        ),
        lineBarsData: [
          LineChartBarData(
            spots: [for (final s in spots) FlSpot(s.x, s.y * sign)],
            color: color,
            barWidth: 2,
            isStrokeCapRound: true,
            isStrokeJoinRound: true,
            dotData: FlDotData(
              show: dots && spots.length <= 40,
              getDotPainter: (_, _, _, _) =>
                  FlDotCirclePainter(radius: 4, color: color, strokeWidth: 2, strokeColor: context.colors.surface),
            ),
            belowBarData: BarAreaData(show: fill, color: color.withValues(alpha: .1)),
          ),
        ],
      ),
    );
  }
}

/// Progress towards a target, with the fill animated from zero.
class ProgressBar extends StatelessWidget {
  const ProgressBar(this.fraction, {super.key, this.label});
  final double fraction;
  final String? label;

  @override
  Widget build(BuildContext context) => Semantics(
    label: label,
    value: '${(fraction * 100).clamp(0, 100).floor()} percent',
    child: ClipRRect(
      borderRadius: BorderRadius.circular(4),
      child: TweenAnimationBuilder<double>(
        tween: Tween(begin: 0, end: fraction.clamp(0, 1)),
        duration: context.motion(600),
        curve: Curves.easeOutCubic,
        builder: (_, v, _) => LinearProgressIndicator(value: v, minHeight: 8),
      ),
    ),
  );
}
