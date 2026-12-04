// Thin REST wrapper around the Google Roads + Places APIs used to disambiguate
// which road a report belongs to when GPS sits on top of a flyover, an
// elevated highway over a service road, or any multi-layer intersection.
//
// Flow: caller hands us a tap location; we call nearestRoads to get every
// road within snap distance, dedupe by placeId, then resolve names via Place
// Details. If only one road comes back, the caller can skip the chooser UI.

import 'dart:async';
import 'dart:convert';
import 'dart:math' as math;

import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;

import '../core/secrets.dart';

/// Coarse OSM-derived classification used when Roads API gives us multiple
/// snaps with the same display name (typical highway main/service split).
/// `null` means we couldn't classify — caller should fall back to the speed
/// heuristic in the chooser UI.
enum RoadClass { mainCarriageway, serviceRoad }

class RoadCandidate {
  final String placeId;
  final LatLng snapped;
  String name;
  RoadClass? roadClass;
  RoadCandidate({
    required this.placeId,
    required this.snapped,
    this.name = '',
    this.roadClass,
  });
}

class RoadsService {
  static const _nearestUrl =
      'https://roads.googleapis.com/v1/nearestRoads';
  static const _placeUrl = 'https://places.googleapis.com/v1/places';

  /// Returns deduped road candidates within snap distance of [point].
  /// Names are best-effort — a Place Details lookup runs per candidate but
  /// silently falls back to an empty string if the request fails.
  /// Returns an empty list on any HTTP error so callers can degrade to the
  /// "no chooser, just save the tap location" path.
  Future<List<RoadCandidate>> nearestRoads(LatLng point) async {
    final uri = Uri.parse(
      '$_nearestUrl?points=${point.latitude},${point.longitude}'
      '&key=$kGoogleMapsRestKey',
    );

    http.Response res;
    try {
      res = await http.get(uri);
    } catch (_) {
      return const [];
    }
    if (res.statusCode != 200) return const [];

    final json = jsonDecode(res.body) as Map<String, dynamic>;
    final snapped =
        (json['snappedPoints'] as List?)?.cast<Map<String, dynamic>>() ??
            const [];

    // Dedupe by placeId — Roads API returns one entry per snap, and a single
    // road can yield multiple snaps if it's long enough to bracket the point.
    final byId = <String, RoadCandidate>{};
    for (final s in snapped) {
      final placeId = s['placeId'] as String?;
      final loc = s['location'] as Map<String, dynamic>?;
      if (placeId == null || loc == null) continue;
      if (byId.containsKey(placeId)) continue;
      byId[placeId] = RoadCandidate(
        placeId: placeId,
        snapped: LatLng(
          (loc['latitude'] as num).toDouble(),
          (loc['longitude'] as num).toDouble(),
        ),
      );
    }

    final list = byId.values.toList();
    if (list.length <= 1) {
      // Only resolve names when the caller actually needs to disambiguate —
      // saves a Place Details call on the common single-road case.
      return list;
    }

    await Future.wait(list.map(_fillName));

    // If two or more candidates share a name (or all names came back empty),
    // a chooser that just lists "NH-48 / NH-48" is useless — try Overpass
    // to label them main carriageway vs service road. Capped at 700 ms so
    // the report flow never stalls more than ~1 s end-to-end.
    final names = list.map((c) => c.name).toList();
    final hasCollision = names.toSet().length < names.length ||
        names.every((n) => n.isEmpty);
    if (hasCollision) {
      try {
        await _classifyWithOverpass(point, list)
            .timeout(const Duration(milliseconds: 700));
      } on TimeoutException {
        // Fall through with roadClass left null — chooser will use the
        // current-speed heuristic instead.
      } catch (_) {
        // Any other Overpass error is non-fatal for the same reason.
      }
    }

    return list;
  }

  /// Queries OSM Overpass for any `highway=*` ways within 30 m of [point]
  /// and tags each candidate with [RoadClass] by snapping to the closest way.
  /// Only does meaningful work when the local network actually has a
  /// main/service split (i.e. at least one high-class way and at least one
  /// `service` way). Mutates the candidates in place.
  Future<void> _classifyWithOverpass(
      LatLng point, List<RoadCandidate> candidates) async {
    const overpassUrl = 'https://overpass-api.de/api/interpreter';
    final query = '[out:json][timeout:1];'
        '(way(around:30,${point.latitude},${point.longitude})[highway];);'
        'out tags geom;';

    final res = await http.post(
      Uri.parse(overpassUrl),
      body: {'data': query},
    );
    if (res.statusCode != 200) return;

    final json = jsonDecode(res.body) as Map<String, dynamic>;
    final elements =
        (json['elements'] as List?)?.cast<Map<String, dynamic>>() ?? const [];

    final ways = <_OsmWay>[];
    bool hasMain = false;
    bool hasService = false;
    for (final el in elements) {
      if (el['type'] != 'way') continue;
      final tags = el['tags'] as Map<String, dynamic>?;
      final highway = tags?['highway'] as String?;
      if (highway == null) continue;
      final geom =
          (el['geometry'] as List?)?.cast<Map<String, dynamic>>() ?? const [];
      final pts = geom
          .map((g) => LatLng(
                (g['lat'] as num).toDouble(),
                (g['lon'] as num).toDouble(),
              ))
          .toList();
      if (pts.isEmpty) continue;
      final cls = _classifyHighwayTag(highway);
      if (cls == RoadClass.mainCarriageway) hasMain = true;
      if (cls == RoadClass.serviceRoad) hasService = true;
      ways.add(_OsmWay(highway: highway, points: pts, klass: cls));
    }

    // Only classify if there's actually a main/service split nearby —
    // otherwise we'd label both candidates "Main carriageway" which is
    // worse than no label.
    if (!(hasMain && hasService)) return;

    for (final c in candidates) {
      _OsmWay? best;
      double bestD = double.infinity;
      for (final w in ways) {
        if (w.klass == null) continue;
        for (final p in w.points) {
          final d = _haversine(c.snapped, p);
          if (d < bestD) {
            bestD = d;
            best = w;
          }
        }
      }
      if (best != null) c.roadClass = best.klass;
    }
  }

  static RoadClass? _classifyHighwayTag(String tag) {
    // OSM highway values that count as a main carriageway for the
    // main/service-road split. Anything else => null (not used for labeling).
    switch (tag) {
      case 'motorway':
      case 'motorway_link':
      case 'trunk':
      case 'trunk_link':
      case 'primary':
      case 'primary_link':
      case 'secondary':
      case 'secondary_link':
      case 'tertiary':
      case 'tertiary_link':
        return RoadClass.mainCarriageway;
      case 'service':
      case 'frontage':
        return RoadClass.serviceRoad;
      default:
        return null;
    }
  }

  static double _haversine(LatLng a, LatLng b) {
    const r = 6371000.0;
    final dLat = (b.latitude - a.latitude) * math.pi / 180.0;
    final dLng = (b.longitude - a.longitude) * math.pi / 180.0;
    final lat1 = a.latitude * math.pi / 180.0;
    final lat2 = b.latitude * math.pi / 180.0;
    final h = math.sin(dLat / 2) * math.sin(dLat / 2) +
        math.cos(lat1) * math.cos(lat2) *
            math.sin(dLng / 2) * math.sin(dLng / 2);
    return 2 * r * math.asin(math.sqrt(h));
  }

  Future<void> _fillName(RoadCandidate c) async {
    final uri = Uri.parse('$_placeUrl/${c.placeId}');
    try {
      final res = await http.get(uri, headers: {
        'X-Goog-Api-Key': kGoogleMapsRestKey,
        'X-Goog-FieldMask': 'displayName,shortFormattedAddress',
      });
      if (res.statusCode != 200) return;
      final json = jsonDecode(res.body) as Map<String, dynamic>;
      final display =
          (json['displayName'] as Map?)?['text'] as String? ?? '';
      final addr = json['shortFormattedAddress'] as String? ?? '';
      c.name = display.isNotEmpty ? display : addr;
    } catch (_) {
      // Leave name empty — chooser falls back to "Road N · <coords>".
    }
  }
}

class _OsmWay {
  final String highway;
  final List<LatLng> points;
  final RoadClass? klass;
  const _OsmWay(
      {required this.highway, required this.points, required this.klass});
}
