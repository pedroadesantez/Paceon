import 'dart:convert';
import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:paceon/features/record/engine/track.dart';

void main() {
  test('the phone reports the same statistics as the server', () {
    final f = jsonDecode(File('test/fixtures/track.json').readAsStringSync());
    final s = TrackSummary.of([for (final p in f['points']) TrackPoint.fromWire(p)]);
    final e = f['expected'];
    expect(s.distance, closeTo(e['distance_m'], 0.5));
    expect(s.maxSpeed, closeTo(e['max_speed_mps'], 0.01));
    expect(s.elevationGain, closeTo(e['elevation_gain_m'], 0.5));
    for (final (mine, theirs) in [(s.splitsKm, e['splits_km'] as List), (s.splitsMi, e['splits_mi'] as List)]) {
      expect(mine, hasLength(theirs.length));
      for (var i = 0; i < mine.length; i++) {
        expect(mine[i].seconds, closeTo(theirs[i]['s'], 0.2));
        expect(mine[i].metres, closeTo(theirs[i]['m'], 0.2));
      }
    }
  });
}
