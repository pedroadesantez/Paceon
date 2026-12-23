import 'dart:math' as math;

/// Mean Earth radius, identical to PostGIS spherical distance, so the live figure on the
/// phone and the saved figure on the server agree.
const earthRadiusM = 6371008.7714150598;

double haversine(double lat1, double lng1, double lat2, double lng2) {
  const rad = math.pi / 180;
  final dLat = (lat2 - lat1) * rad, dLng = (lng2 - lng1) * rad;
  final a =
      math.pow(math.sin(dLat / 2), 2) + math.cos(lat1 * rad) * math.cos(lat2 * rad) * math.pow(math.sin(dLng / 2), 2);
  return 2 * earthRadiusM * math.asin(math.min(1, math.sqrt(a)));
}

typedef LatLngPoint = ({double lat, double lng});

/// Google encoded polyline, precision 5.
List<LatLngPoint> decodePolyline(String encoded) {
  final out = <LatLngPoint>[];
  var i = 0, lat = 0, lng = 0;
  int next() {
    var shift = 0, result = 0, byte = 0x20;
    while (byte >= 0x20 && i < encoded.length) {
      byte = encoded.codeUnitAt(i++) - 63;
      result |= (byte & 0x1f) << shift;
      shift += 5;
    }
    return (result & 1) != 0 ? -(result >> 1) - 1 : result >> 1;
  }

  while (i < encoded.length) {
    lat += next();
    lng += next();
    out.add((lat: lat / 1e5, lng: lng / 1e5));
  }
  return out;
}

String encodePolyline(Iterable<LatLngPoint> points) {
  final out = StringBuffer();
  var pLat = 0, pLng = 0;
  void write(int delta) {
    var v = delta < 0 ? -(delta * 2) - 1 : delta * 2;
    while (v >= 0x20) {
      out.writeCharCode((0x20 | (v & 0x1f)) + 63);
      v >>= 5;
    }
    out.writeCharCode(v + 63);
  }

  for (final p in points) {
    final lat = (p.lat * 1e5).round(), lng = (p.lng * 1e5).round();
    write(lat - pLat);
    write(lng - pLng);
    pLat = lat;
    pLng = lng;
  }
  return out.toString();
}
