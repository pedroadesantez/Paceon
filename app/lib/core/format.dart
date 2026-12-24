import 'package:intl/intl.dart';

import 'sport.dart';

/// Turns metres and seconds into what the athlete reads, in their units.
class Units {
  const Units({this.imperial = false});

  final bool imperial;

  double get distanceUnit => imperial ? 1609.344 : 1000;
  String get distanceLabel => imperial ? 'mi' : 'km';
  String get speedLabel => imperial ? 'mph' : 'km/h';
  String get paceLabel => imperial ? '/mi' : '/km';
  String get climbLabel => imperial ? 'ft' : 'm';

  /// Truncated, not rounded: 9.996 km is not yet 10.
  String distance(num metres, {int digits = 2}) {
    final scale = digits == 2 ? 100 : (digits == 1 ? 10 : 1);
    final v = (metres / distanceUnit * scale + 1e-6).floor() / scale;
    return NumberFormat.decimalPatternDigits(decimalDigits: digits).format(v);
  }

  String distanceWithUnit(num metres, {int digits = 2}) => '${distance(metres, digits: digits)} $distanceLabel';

  /// For distances around you: "230 m", "3.2 km", "400 ft", "1.1 mi".
  String nearby(num metres) {
    final small = imperial ? metres * 3.28084 : metres;
    return small < 1000 ? '${small.round()} ${imperial ? 'ft' : 'm'}' : distanceWithUnit(metres, digits: 1);
  }

  String pace(num metresPerSecond) {
    if (metresPerSecond < 0.2) return '--:--';
    final s = (distanceUnit / metresPerSecond).round();
    return '${s ~/ 60}:${(s % 60).toString().padLeft(2, '0')}';
  }

  String speed(num metresPerSecond) => (metresPerSecond * 3600 / distanceUnit).toStringAsFixed(1);
  String climb(num? metres) =>
      metres == null ? '--' : NumberFormat.decimalPattern().format((metres * (imperial ? 3.28084 : 1)).round());

  /// Pace for people on foot, speed for people on wheels.
  ({String label, String value, String unit}) effort(Sport sport, num mps, {String prefix = 'Avg'}) => sport.usesPace
      ? (label: '$prefix pace', value: pace(mps), unit: paceLabel)
      : (label: '$prefix speed', value: speed(mps), unit: speedLabel);
}

String formatDuration(num seconds) {
  final s = seconds.floor(), h = s ~/ 3600;
  final mm = (s ~/ 60 % 60).toString(), ss = (s % 60).toString().padLeft(2, '0');
  return h > 0 ? '$h:${mm.padLeft(2, '0')}:$ss' : '$mm:$ss';
}

/// For totals, where seconds are noise: "12h 05m".
String formatLongDuration(num seconds) {
  final m = seconds ~/ 60;
  return m < 60 ? '${m}m' : '${NumberFormat.decimalPattern().format(m ~/ 60)}h ${(m % 60).toString().padLeft(2, '0')}m';
}

String formatWhen(DateTime time, {DateTime? now}) {
  final t = time.toLocal(), n = (now ?? DateTime.now()).toLocal();
  final days = DateTime.utc(n.year, n.month, n.day).difference(DateTime.utc(t.year, t.month, t.day)).inDays;
  final clock = DateFormat.jm().format(t);
  if (days == 0) return 'Today, $clock';
  if (days == 1) return 'Yesterday, $clock';
  return DateFormat(t.year == n.year ? 'EEE d MMM, ' : 'd MMM y, ').format(t) + clock;
}

String formatAgo(DateTime time, {DateTime? now}) {
  final d = (now ?? DateTime.now()).difference(time);
  if (d.inMinutes < 1) return 'now';
  if (d.inHours < 1) return '${d.inMinutes}m';
  if (d.inDays < 1) return '${d.inHours}h';
  if (d.inDays < 7) return '${d.inDays}d';
  return DateFormat('d MMM').format(time.toLocal());
}

String defaultTitle(Sport sport, DateTime start) {
  final h = start.toLocal().hour;
  final part = h < 5 ? 'Night' : (h < 12 ? 'Morning' : (h < 17 ? 'Afternoon' : (h < 21 ? 'Evening' : 'Night')));
  return '$part ${sport.label.toLowerCase()}';
}
