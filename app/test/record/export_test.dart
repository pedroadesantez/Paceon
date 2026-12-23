import 'dart:convert';
import 'dart:typed_data';

import 'package:flutter_test/flutter_test.dart';
import 'package:paceon/features/record/engine/track.dart';
import 'package:paceon/features/record/gpx.dart';
import 'package:paceon/features/record/photo_intake.dart';

List<int> seg(int marker, List<int> data) => [0xFF, marker, (data.length + 2) >> 8, (data.length + 2) & 255, ...data];

void main() {
  test('JPEG: location metadata is removed, image and orientation stay', () {
    final exif = [
      ...ascii.encode('Exif'),
      0,
      0,
      0x49,
      0x49,
      42,
      0,
      8,
      0,
      0,
      0,
      1,
      0,
      0x12,
      1,
      3,
      0,
      1,
      0,
      0,
      0,
      6,
      0,
      0,
      0,
      0,
      0,
      0,
      0,
      ...ascii.encode('GPS-1.2921,36.8219'),
    ];
    final photo = Uint8List.fromList([
      0xFF,
      0xD8,
      ...seg(0xE0, ascii.encode('JFIF')),
      ...seg(0xE1, exif),
      ...seg(0xE1, ascii.encode('http://ns.adobe.com/xap GPSLatitude')),
      ...seg(0xFE, ascii.encode('GPS comment')),
      ...seg(0xDB, [1, 2, 3]),
      ...seg(0xDA, [9]),
      10,
      11,
      12,
      0xFF,
      0xD9,
      ...ascii.encode('GPS trailer'), //
    ]);
    final clean = stripMetadata(photo)!, text = latin1.decode(clean);
    expect(text, isNot(contains('GPS')));
    expect(text, contains('JFIF'));
    expect(clean.sublist(clean.length - 5), [10, 11, 12, 0xFF, 0xD9]);
    expect(stripMetadata(clean), clean, reason: 'orientation is readable again after cleaning');
  });

  test('PNG metadata is removed; unknown formats are refused', () {
    List<int> chunk(String type, List<int> d) => [0, 0, 0, d.length, ...ascii.encode(type), ...d, 0, 0, 0, 0];
    final png = Uint8List.fromList([
      0x89,
      0x50,
      0x4E,
      0x47,
      0x0D,
      0x0A,
      0x1A,
      0x0A,
      ...chunk('IHDR', [1]),
      ...chunk('eXIf', ascii.encode('GPS')),
      ...chunk('IDAT', [2]),
      ...chunk('IEND', []),
    ]);
    final text = latin1.decode(stripMetadata(png)!);
    expect(text, allOf(contains('IDAT'), contains('IEND'), isNot(contains('GPS'))));
    expect(stripMetadata(Uint8List.fromList(ascii.encode('ftypheic not an image we can clean'))), isNull);
  });

  test('GPX has one segment per recorded stretch and escapes the title', () {
    TrackPoint p(int s, int t) =>
        TrackPoint(segment: s, timeMs: t, lat: -1.29, lng: 36.82, accuracy: 5, altitude: 1661.24);
    final gpx = toGpx(title: 'Hills & <heat>', points: [p(0, 0), p(0, 1000), p(1, 9000)]);
    expect('<trkseg>'.allMatches(gpx), hasLength(2));
    expect('</trkseg>'.allMatches(gpx), hasLength(2));
    expect(
      gpx,
      allOf(contains('Hills &amp; &lt;heat&gt;'), contains('<ele>1661.2</ele>'), contains('1970-01-01T00:00:01.000Z')),
    );
  });
}
