// GPS spike/outlier rejection for the route polyline.
//
// Consumer GPS occasionally emits a "teleport" fix — a single point
// flung tens to hundreds of metres off the true path, then the next
// fix snaps back. On the map it yanks the polyline out to a random
// spot and back; it also inflates trip distance. Observed on real
// drives at up to ~290 m of excursion between fixes stamped at the
// same millisecond.
//
// The fix matches the intuition exactly: for each point, look at the
// point before and after; if the middle one juts far off the straight
// line between its neighbours (a physically implausible out-and-back),
// it's a lie — drop it so the route runs prev→next along the real
// road. Pure geometry, no map-matching service needed.

import 'dart:math';

import 'package:google_maps_flutter/google_maps_flutter.dart';

import '../core/models.dart';

/// Metres between two lat/lng points (equirectangular approximation —
/// accurate to <0.5% at the sub-km scale between consecutive fixes).
double gpsMetres(LatLng a, LatLng b) {
  const r = 6371000.0;
  final latMid = (a.latitude + b.latitude) / 2 * pi / 180.0;
  final dx = (b.longitude - a.longitude) * pi / 180.0 * cos(latMid) * r;
  final dy = (b.latitude - a.latitude) * pi / 180.0 * r;
  return sqrt(dx * dx + dy * dy);
}

/// Perpendicular distance (metres) from [p] to the line through [a] and
/// [b] — how far [p] juts off the straight prev→next path. Falls back
/// to the point distance when a and b coincide.
double _perpMetres(LatLng p, LatLng a, LatLng b) {
  const r = 6371000.0;
  final latMid = (a.latitude + p.latitude + b.latitude) / 3 * pi / 180.0;
  double ex(LatLng q) => q.longitude * pi / 180.0 * cos(latMid) * r;
  double ey(LatLng q) => q.latitude * pi / 180.0 * r;
  final ax = ex(a), ay = ey(a), bx = ex(b), by = ey(b);
  final px = ex(p), py = ey(p);
  final dx = bx - ax, dy = by - ay;
  final segLen = sqrt(dx * dx + dy * dy);
  if (segLen < 1e-6) {
    final qx = px - ax, qy = py - ay;
    return sqrt(qx * qx + qy * qy);
  }
  // |cross product| / |segment|.
  final cross = ((px - ax) * dy - (py - ay) * dx).abs();
  return cross / segLen;
}

/// Removes teleport spikes from [route].
///
/// A point is a spike when it lies more than [perpThresholdM] metres
/// off the straight line between the previous KEPT point and the next
/// point AND it is at least that far from the previous point (so a
/// dense cluster of near-identical fixes is never thinned). Comparing
/// against the previous *kept* point means consecutive spikes are all
/// caught in one pass; a second pass mops up anything exposed by the
/// first. Endpoints are always preserved.
///
/// Default threshold 50 m sits far above normal GPS noise (~5-20 m)
/// and above any legitimate 1 Hz step even at highway speed (~30 m),
/// so real corners survive and only teleports are cut.
List<RoutePoint> filterGpsSpikes(
  List<RoutePoint> route, {
  double perpThresholdM = 50.0,
  int maxPasses = 3,
}) {
  if (route.length < 3) return route;
  var pts = route;
  for (var pass = 0; pass < maxPasses; pass++) {
    final kept = <RoutePoint>[pts.first];
    var removed = 0;
    for (var i = 1; i < pts.length - 1; i++) {
      final prev = kept.last.position;
      final cur = pts[i].position;
      final next = pts[i + 1].position;
      final perp = _perpMetres(cur, prev, next);
      if (perp > perpThresholdM && gpsMetres(prev, cur) > perpThresholdM) {
        removed++; // drop the spike
      } else {
        kept.add(pts[i]);
      }
    }
    kept.add(pts.last);
    pts = kept;
    if (removed == 0) break;
  }
  return pts;
}

/// Great-circle-ish route length in kilometres, summed over the
/// (already spike-filtered) points. Kept here so distance is computed
/// from the same cleaned track the polyline is drawn from — no more
/// blip-inflated distance.
double routeDistanceKm(List<RoutePoint> route) {
  var m = 0.0;
  for (var i = 1; i < route.length; i++) {
    m += gpsMetres(route[i - 1].position, route[i].position);
  }
  return m / 1000.0;
}
