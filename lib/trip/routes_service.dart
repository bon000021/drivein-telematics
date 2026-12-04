// Thin REST wrapper around the Google Routes API (computeRoutes). Returns
// the planned driving route from origin → destination split into per-segment
// LatLng polylines colored by live traffic state (green / yellow / orange /
// red) so the map can render traffic-aware route preview.
//
// Uses the TRAFFIC_AWARE_OPTIMAL routing preference + asks for the
// travelAdvisory.speedReadingIntervals field, which gives us [start, end)
// indices into the encoded polyline along with a speed bucket per range.

import 'dart:convert';

import 'package:flutter/material.dart';
import 'package:flutter_polyline_points/flutter_polyline_points.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;

import '../core/secrets.dart';

enum TrafficSpeed { normal, slow, trafficJam, noData }

class TrafficSegment {
  final List<LatLng> points;
  final TrafficSpeed speed;
  const TrafficSegment({required this.points, required this.speed});

  Color get color {
    switch (speed) {
      case TrafficSpeed.normal:
        return const Color(0xFF34C759); // green
      case TrafficSpeed.slow:
        return const Color(0xFFFF9F0A); // amber
      case TrafficSpeed.trafficJam:
        return const Color(0xFFFF3B30); // red
      case TrafficSpeed.noData:
        return const Color(0xFF8E8E93); // grey
    }
  }
}

class RouteResult {
  final List<TrafficSegment> segments;
  final List<LatLng> fullPath;
  final int distanceMeters;
  final int durationSeconds;
  const RouteResult({
    required this.segments,
    required this.fullPath,
    required this.distanceMeters,
    required this.durationSeconds,
  });
}

class RoutesService {
  static const _url =
      'https://routes.googleapis.com/directions/v2:computeRoutes';

  /// Fetches a driving route from [origin] to [destination] with live
  /// traffic-coloured segments. Returns null on any HTTP / parse failure.
  Future<RouteResult?> fetchRoute({
    required LatLng origin,
    required LatLng destination,
  }) async {
    final body = {
      'origin': {
        'location': {
          'latLng': {
            'latitude': origin.latitude,
            'longitude': origin.longitude,
          },
        },
      },
      'destination': {
        'location': {
          'latLng': {
            'latitude': destination.latitude,
            'longitude': destination.longitude,
          },
        },
      },
      'travelMode': 'DRIVE',
      'routingPreference': 'TRAFFIC_AWARE_OPTIMAL',
      'extraComputations': ['TRAFFIC_ON_POLYLINE'],
      'polylineQuality': 'HIGH_QUALITY',
    };

    final res = await http.post(
      Uri.parse(_url),
      headers: {
        'Content-Type': 'application/json',
        'X-Goog-Api-Key': kGoogleMapsRestKey,
        'X-Goog-FieldMask':
            'routes.distanceMeters,routes.duration,routes.polyline.encodedPolyline,'
            'routes.travelAdvisory.speedReadingIntervals',
      },
      body: jsonEncode(body),
    );

    if (res.statusCode != 200) return null;

    final json = jsonDecode(res.body) as Map<String, dynamic>;
    final routes =
        (json['routes'] as List?)?.cast<Map<String, dynamic>>() ?? const [];
    if (routes.isEmpty) return null;

    final route = routes.first;
    final encoded =
        (route['polyline'] as Map?)?['encodedPolyline'] as String?;
    if (encoded == null) return null;

    final points = PolylinePoints()
        .decodePolyline(encoded)
        .map((p) => LatLng(p.latitude, p.longitude))
        .toList();
    if (points.isEmpty) return null;

    final intervals = ((route['travelAdvisory'] as Map?)?['speedReadingIntervals']
            as List?)
        ?.cast<Map<String, dynamic>>();

    final segments = <TrafficSegment>[];
    if (intervals == null || intervals.isEmpty) {
      // No traffic data — single grey/no-data segment.
      segments.add(TrafficSegment(points: points, speed: TrafficSpeed.noData));
    } else {
      for (final iv in intervals) {
        final start = (iv['startPolylinePointIndex'] as int?) ?? 0;
        final end = (iv['endPolylinePointIndex'] as int?) ?? points.length - 1;
        final speedStr = iv['speed'] as String? ?? 'SPEED_UNSPECIFIED';
        if (end <= start) continue;
        // Slice is inclusive of both endpoints so adjacent segments share a
        // joining vertex and render as a continuous line.
        final clampedEnd = end.clamp(0, points.length - 1);
        final clampedStart = start.clamp(0, points.length - 1);
        segments.add(TrafficSegment(
          points: points.sublist(clampedStart, clampedEnd + 1),
          speed: _speedFromString(speedStr),
        ));
      }
    }

    final dist = (route['distanceMeters'] as num?)?.toInt() ?? 0;
    final durStr = route['duration'] as String? ?? '0s';
    // duration comes back as e.g. "734s"
    final dur = int.tryParse(durStr.replaceAll('s', '')) ?? 0;

    return RouteResult(
      segments: segments,
      fullPath: points,
      distanceMeters: dist,
      durationSeconds: dur,
    );
  }

  TrafficSpeed _speedFromString(String s) {
    switch (s) {
      case 'NORMAL':
        return TrafficSpeed.normal;
      case 'SLOW':
        return TrafficSpeed.slow;
      case 'TRAFFIC_JAM':
        return TrafficSpeed.trafficJam;
      default:
        return TrafficSpeed.noData;
    }
  }
}
