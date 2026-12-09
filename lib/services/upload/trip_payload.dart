// Serializer that converts a finished TripStopResult plus driver/fleet
// identity into the compact JSON packet uploaded to the fleet backend.
//
// Summary-only: subscores, counts, max speed, start/end timestamps. The
// per-event list and raw CSV are NOT included — those stay on the
// device and would only be fetched on-demand for audit cases. Typical
// payload is ~2-5 KB.
//
// Driver/fleet IDs come from SharedPreferences (see [kDriverIdPref] /
// [kFleetIdPref] in core/prefs.dart). If either is missing the caller
// should not enqueue — there's no point uploading orphaned data.

import 'dart:convert';

import '../../trip/trip_engine.dart' show TripStopResult;
import 'polyline_encoder.dart';

/// Builds the JSON-encodable map for one finished trip. Pure function:
/// no side effects, no SharedPreferences access — the caller supplies
/// the identity fields it already loaded.
///
/// The `events` and `route_polyline` arrays are extracted from
/// [TripStopResult.sensorLog]: events from rows with a non-empty
/// `event` column, polyline from rows with a GPS fix downsampled to
/// 1 Hz. Both end up as columns on the `trips` table (`events` jsonb,
/// `route_polyline` text — see supabase/schema.sql).
Map<String, dynamic> buildTripPayload({
  required TripStopResult result,
  required String tripId,
  required String driverId,
  required String fleetId,
  required String vehicleClass,
  required String appVersion,
}) {
  final startedAt = result.tripDate;
  final endedAt = startedAt.add(Duration(seconds: result.seconds));
  return <String, dynamic>{
    'trip_id': tripId,
    'driver_id': driverId,
    'fleet_id': fleetId,
    'vehicle_class': vehicleClass,
    'started_at': startedAt.toUtc().toIso8601String(),
    'ended_at': endedAt.toUtc().toIso8601String(),
    'score': result.score,
    'distance_km': result.distanceKm,
    'duration_seconds': result.seconds,
    'max_speed_kmh': result.maxSpeedKmh,
    'subscores': <String, int>{
      'smoothness': result.smoothness,
      'speed': result.speedSub,
      'context': result.contextSub,
      // No per-trip consistency on TripStopResult itself — it's computed
      // against history at write time. Mirror the home-dashboard default
      // so the dashboard schema stays uniform.
      'consistency': 100,
    },
    'counts': <String, int>{
      'brake': result.braking,
      'accel': result.acceleration,
      'turn': result.turns,
      'crash': result.crashCount,
      'speeding_seconds': result.speedingSeconds,
    },
    'events': _extractEvents(result),
    'route_polyline': _extractRoutePolyline(result),
    'app_version': appVersion,
    // Beacon vehicle binding (prototype, feature-flag default OFF).
    // Included ONLY when a beacon was bound — a payload carrying these
    // keys requires migration 017's columns to exist, and PostgREST
    // rejects unknown columns. With the flag off (every current user)
    // the keys are absent and payloads are byte-identical to before.
    // Landed in the schema day-one so pilot trips are never
    // vehicle-unattributable (see hardware/README.md).
    'beacon_fleet_id': ?result.beaconFleetId,
    'beacon_vehicle_id': ?result.beaconVehicleId,
  };
}

/// Pulls the harsh-event list out of the sensor log. Each event row
/// (those with a non-empty `event` column like 'BRAKE2', 'TURN1+ACCEL2',
/// 'CRASH?') becomes one JSON entry with timestamp + location + type
/// + severity tier + speed. The dashboard renders these as map pins
/// on the per-trip detail page.
///
/// Trailing '?' (low-confidence marker) is preserved in `kept`: the
/// front-end can render filtered events differently from kept ones.
List<Map<String, dynamic>> _extractEvents(TripStopResult result) {
  final events = <Map<String, dynamic>>[];
  final trace = result.sensorLog;
  if (trace.isEmpty) return events;
  for (final row in trace) {
    if (row.event.isEmpty) continue;
    // An event row may stamp multiple labels separated by '+', e.g.
    // 'BRAKE2+TURN1'. Split so the dashboard can place a pin per
    // distinct event type.
    for (final label in row.event.split('+')) {
      if (label.isEmpty) continue;
      final kept = !label.endsWith('?');
      final cleanLabel = kept ? label : label.substring(0, label.length - 1);
      // Extract trailing digit as severity tier; default to 1.
      int severity = 1;
      String type = cleanLabel;
      if (cleanLabel.isNotEmpty &&
          int.tryParse(cleanLabel[cleanLabel.length - 1]) != null) {
        severity = int.parse(cleanLabel[cleanLabel.length - 1]);
        type = cleanLabel.substring(0, cleanLabel.length - 1);
      }
      events.add(<String, dynamic>{
        'at': DateTime.fromMillisecondsSinceEpoch(row.tsMs, isUtc: true)
            .toIso8601String(),
        'lat': row.lat,
        'lng': row.lng,
        'type': type,
        'severity': severity,
        'speed_kmh': row.speedKmh,
        'kept': kept,
      });
    }
  }
  return events;
}

/// Encodes the trip's GPS trail as a Google-encoded polyline string.
/// Rows without a fix (lat/lng null) are skipped; the rest are
/// downsampled to 1 Hz before encoding — see polyline_encoder.dart
/// for the size / fidelity trade-off rationale.
String _extractRoutePolyline(TripStopResult result) {
  final samples = <({int tsMs, double lat, double lng})>[];
  for (final row in result.sensorLog) {
    final lat = row.lat;
    final lng = row.lng;
    if (lat == null || lng == null) continue;
    samples.add((tsMs: row.tsMs, lat: lat, lng: lng));
  }
  return buildRoutePolyline(samples);
}

/// Convenience wrapper for the upload queue — encodes the payload as a
/// JSON string ready to drop into `pending_uploads.payload_json`.
String encodeTripPayload(Map<String, dynamic> payload) =>
    jsonEncode(payload);
