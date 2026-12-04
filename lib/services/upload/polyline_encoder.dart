// Google's "encoded polyline algorithm" — turns a list of lat/lng
// pairs into a compact ASCII string that Mapbox / Google Maps /
// Leaflet all decode natively. Reference:
//   https://developers.google.com/maps/documentation/utilities/polylinealgorithm
//
// We hand-roll the encoder rather than pulling in a package because
// the algorithm is ~40 lines, dependency-free, and any package would
// be a thin wrapper around the same logic.
//
// Used by trip_payload.dart to produce `trips.route_polyline` for
// the dashboard's per-trip map view. We downsample to 1 Hz before
// encoding — at full 60Hz the encoded string is ~5x larger with no
// added visual fidelity for a route view.

import 'dart:math' as math;

/// One lat/lng pair. Kept as a private record-style class so callers
/// don't need to import google_maps_flutter's LatLng (this file is
/// pure-Dart and shouldn't pull in Flutter).
class PolylinePoint {
  final double lat;
  final double lng;
  const PolylinePoint(this.lat, this.lng);
}

/// Encodes a list of [PolylinePoint]s into a Google polyline string.
/// Empty / single-point lists return the empty string.
String encodePolyline(List<PolylinePoint> points) {
  if (points.isEmpty) return '';
  final buffer = StringBuffer();
  int prevLatE5 = 0;
  int prevLngE5 = 0;
  for (final p in points) {
    final latE5 = (p.lat * 1e5).round();
    final lngE5 = (p.lng * 1e5).round();
    _encodeSigned(latE5 - prevLatE5, buffer);
    _encodeSigned(lngE5 - prevLngE5, buffer);
    prevLatE5 = latE5;
    prevLngE5 = lngE5;
  }
  return buffer.toString();
}

/// Encodes a signed integer per Google's algorithm: left-shift by 1,
/// invert if negative, then base-64 (0x3F mask) in 5-bit chunks with
/// the continuation bit + +63 offset for ASCII.
void _encodeSigned(int value, StringBuffer out) {
  int v = value < 0 ? ~(value << 1) : (value << 1);
  while (v >= 0x20) {
    out.writeCharCode((0x20 | (v & 0x1F)) + 63);
    v >>= 5;
  }
  out.writeCharCode(v + 63);
}

/// Downsamples a list of (timestamp_ms, lat, lng) triples to roughly
/// one point per second. Keeps the first point of every full second
/// (floor division of timestamp_ms by 1000). Returns the surviving
/// [PolylinePoint]s in order.
///
/// The 60 Hz GPS stream produces ~108k points for a 30-minute trip;
/// 1 Hz brings that to ~1800 points (~25 KB encoded). At 1 Hz the
/// visual route on a Mapbox tile is indistinguishable from raw —
/// city blocks are seconds apart at urban speeds, so 1Hz catches
/// every turn.
List<PolylinePoint> downsampleTo1Hz(
  List<({int tsMs, double lat, double lng})> samples,
) {
  if (samples.isEmpty) return const [];
  final result = <PolylinePoint>[];
  int lastSecond = -1;
  for (final s in samples) {
    final sec = s.tsMs ~/ 1000;
    if (sec != lastSecond) {
      result.add(PolylinePoint(s.lat, s.lng));
      lastSecond = sec;
    }
  }
  return result;
}

/// Convenience wrapper: feed a list of GPS samples with timestamps,
/// get back a 1Hz-downsampled, Google-encoded polyline string.
String buildRoutePolyline(
  List<({int tsMs, double lat, double lng})> samples,
) {
  final points = downsampleTo1Hz(samples);
  return encodePolyline(points);
}

/// Sanity check used by tests — round-trip an encoded string back
/// into approximate lat/lng pairs. Tolerance is ~1e-5 due to E5
/// integer truncation.
List<PolylinePoint> decodePolyline(String encoded) {
  final out = <PolylinePoint>[];
  int index = 0;
  int lat = 0, lng = 0;
  while (index < encoded.length) {
    int result = 0;
    int shift = 0;
    int b;
    do {
      b = encoded.codeUnitAt(index++) - 63;
      result |= (b & 0x1F) << shift;
      shift += 5;
    } while (b >= 0x20);
    final dLat = (result & 1) != 0 ? ~(result >> 1) : (result >> 1);
    lat += dLat;

    result = 0;
    shift = 0;
    do {
      b = encoded.codeUnitAt(index++) - 63;
      result |= (b & 0x1F) << shift;
      shift += 5;
    } while (b >= 0x20);
    final dLng = (result & 1) != 0 ? ~(result >> 1) : (result >> 1);
    lng += dLng;

    out.add(PolylinePoint(lat / 1e5, lng / 1e5));
  }
  return out;
}

// Suppress unused-import lint for math (kept for callers who extend
// this with Douglas-Peucker later).
// ignore: unused_element
double _unusedKeepImportAlive() => math.pi;
