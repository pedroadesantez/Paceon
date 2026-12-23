import 'engine/track.dart';

String _xml(String s) => s.replaceAll('&', '&amp;').replaceAll('<', '&lt;').replaceAll('>', '&gt;');

/// GPX 1.1, readable by other fitness apps and mapping tools.
String toGpx({required String title, required List<TrackPoint> points}) {
  final b = StringBuffer(
    '<?xml version="1.0" encoding="UTF-8"?>\n'
    '<gpx version="1.1" creator="Paceon" xmlns="http://www.topografix.com/GPX/1/1"><trk><name>${_xml(title)}</name>',
  );
  int? segment;
  for (final p in points) {
    if (p.segment != segment) {
      b.write(segment == null ? '<trkseg>' : '</trkseg><trkseg>');
      segment = p.segment;
    }
    b.write('<trkpt lat="${p.lat}" lon="${p.lng}">');
    if (p.altitude != null) b.write('<ele>${p.altitude!.toStringAsFixed(1)}</ele>');
    b.write('<time>${DateTime.fromMillisecondsSinceEpoch(p.timeMs, isUtc: true).toIso8601String()}</time></trkpt>');
  }
  if (segment != null) b.write('</trkseg>');
  b.write('</trk></gpx>\n');
  return b.toString();
}
