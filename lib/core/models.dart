// Core domain models shared across the app.
//
// Kept free of Flutter Material/Cupertino imports so they remain cheap to
// include from any layer. `Color` comes from `dart:ui` indirectly via
// `package:flutter/painting.dart`, but we pull it in from Material for
// consistency with the rest of the codebase.

import 'package:flutter/material.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

enum RouteQuality { good, caution, bad }

class RoutePoint {
  final LatLng position;
  final RouteQuality quality;
  const RoutePoint(this.position, this.quality);
}

/// Compact sensor reading logged during a trip for beta analysis.
class SensorRow {
  final int tsMs;
  final double ax, ay, az, gz, speedKmh, relX, relY;
  // '', 'BRAKE1'..'BRAKE3', 'ACCEL1'..'ACCEL3', 'TURN1'..'TURN3', 'CRASH',
  // and combinations like 'BRAKE2+TURN1'. Severity digit is the tier from
  // _analyzeMotion (1=moderate, 2=hard, 3=severe). A trailing '?'
  // (e.g. 'BRAKE2?', 'CRASH?') means the event fired during a
  // low-confidence calibration window — deduction was halved (or the
  // crash was suppressed entirely).
  final String event;
  // GPS state at the most recent location update. Sampled per-row (not
  // per-GPS-fix) so accel samples between fixes carry the last known
  // position. Both null until the first fix arrives. Together with the
  // existing accel/speed columns these unlock offline replay of trips
  // through the speed-limit provider — without lat/lng in the CSV,
  // replay scripts have to fall back to the heuristic limit for every
  // sample even when production scoring used real OSM data.
  final double? lat;
  final double? lng;
  // GPS course-over-ground at the most recent fix (degrees, 0..360).
  // Null when GPS hasn't yet reported a heading (cold start or speed
  // too low for course fitting). Useful for debugging turn corroboration.
  final double? gpsHeading;
  // Raw OSM-derived speed limit at this sample's GPS point (km/h).
  // Null when the engine fell back to its heuristic (network failure,
  // cold cache, no mapped road, or provider returned null). Distinguishes
  // "OSM said 40" from "OSM gave us nothing, we used 80 fallback".
  final int? osmLimitKmh;
  // Effective speed limit actually used for scoring (OSM + tolerance +
  // floor, OR the heuristic 80/120 fallback when OSM is null). Always
  // populated.
  final int effectiveLimitKmh;
  // True when the engine's adaptive highway-mode flag was active at
  // this tick (30+ s sustained ≥70 km/h, hysteresis exit at <50).
  final bool isHighway;
  const SensorRow(
    this.tsMs,
    this.ax,
    this.ay,
    this.az,
    this.gz,
    this.speedKmh,
    this.relX,
    this.relY,
    this.event, {
    this.lat,
    this.lng,
    this.gpsHeading,
    this.osmLimitKmh,
    required this.effectiveLimitKmh,
    required this.isHighway,
  });
}

class ReportEvent {
  final String emoji;
  final String label;
  final Color color;
  const ReportEvent(this.emoji, this.label, this.color);
}

class ReportPlacement {
  final String id;
  final LatLng position;
  final int eventIndex;
  /// Roads API placeId of the road the user picked (or that was the only
  /// candidate). Null when the disambiguation lookup failed or returned
  /// nothing — backend will treat those as best-effort tap-location pins.
  final String? roadPlaceId;
  ReportPlacement(this.id, this.position, this.eventIndex,
      {this.roadPlaceId});
}
