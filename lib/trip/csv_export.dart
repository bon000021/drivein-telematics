// Trip CSV writer. Serialises a SensorRow log to disk under the app
// documents directory and registers the file in beta_sessions so it can
// be reopened from BetaTestingScreen.

import 'dart:io';
import 'dart:math' as math;

import 'package:path_provider/path_provider.dart';

import '../core/db.dart';
import '../core/models.dart';

/// Gap signature of a trip's sensor log. Computed once and shared by
/// the CSV header writer and the trip-summary "part of this trip
/// wasn't recorded" honesty note so both agree on the numbers.
class TripGapStats {
  final int gapCountTotal;
  final int gapCountOver5s;
  final double gapSecondsTotal;
  /// Seconds of gap where the car was moving on at least one side —
  /// the load-bearing number. A long moving-gap is Doze / sensor-
  /// throttle data loss; a long stationary-gap is just a parking stop.
  final double gapSecondsMoving;
  const TripGapStats({
    required this.gapCountTotal,
    required this.gapCountOver5s,
    required this.gapSecondsTotal,
    required this.gapSecondsMoving,
  });

  static const TripGapStats empty = TripGapStats(
    gapCountTotal: 0,
    gapCountOver5s: 0,
    gapSecondsTotal: 0,
    gapSecondsMoving: 0,
  );
}

/// GPS displacement across a gap above which the gap counts as
/// data-loss regardless of endpoint speeds. 200 m is far beyond parked
/// GPS jitter (~20 m accuracy) but far below any real freeze's
/// displacement (observed: 9-15 km).
const double _kGapDisplacementThresholdM = 200.0;

/// Walk a sensor log once and extract its gap signature. A "gap" is
/// any pair of consecutive samples > 500 ms apart (normal cadence is
/// ~20 Hz / 50 ms). A gap counts as "moving" (= data loss, not a
/// legitimate parking stop) when EITHER:
///   1. either endpoint speed is > 5 km/h (OR-of-speeds — a gap that
///      ends at a destination has post-speed 0 but is still real loss;
///      2026-06-04 fix), OR
///   2. GPS displacement across the gap exceeds 200 m (2026-07-05 fix:
///      the 2026-07-04 drive froze while momentarily stopped and woke
///      after parking — speed 0 on BOTH sides — yet covered 9.2 km in
///      the gap. Speeds alone can't see a standstill-bracketed freeze;
///      displacement can.)
TripGapStats computeGapStats(List<SensorRow> log) {
  int gapCountTotal = 0;
  int gapCountOver5s = 0;
  double gapSecondsTotal = 0;
  double gapSecondsMoving = 0;
  for (var i = 1; i < log.length; i++) {
    final prev = log[i - 1];
    final cur = log[i];
    final dtMs = cur.tsMs - prev.tsMs;
    if (dtMs <= 500) continue;
    gapCountTotal++;
    final dtS = dtMs / 1000.0;
    gapSecondsTotal += dtS;
    if (dtMs > 5000) gapCountOver5s++;
    final speedSaysMoving = prev.speedKmh > 5 || cur.speedKmh > 5;
    final displacementSaysMoving = _gapDisplacementM(prev, cur) >
        _kGapDisplacementThresholdM;
    if (speedSaysMoving || displacementSaysMoving) {
      gapSecondsMoving += dtS;
    }
  }
  return TripGapStats(
    gapCountTotal: gapCountTotal,
    gapCountOver5s: gapCountOver5s,
    gapSecondsTotal: gapSecondsTotal,
    gapSecondsMoving: gapSecondsMoving,
  );
}

/// Haversine distance (metres) between the GPS fixes on either side of
/// a gap. 0 when either side lacks a fix — displacement then simply
/// doesn't contribute and the speed criterion stands alone.
double _gapDisplacementM(SensorRow a, SensorRow b) {
  final lat1 = a.lat, lng1 = a.lng, lat2 = b.lat, lng2 = b.lng;
  if (lat1 == null || lng1 == null || lat2 == null || lng2 == null) {
    return 0;
  }
  const r = 6371000.0;
  final p1 = lat1 * math.pi / 180;
  final p2 = lat2 * math.pi / 180;
  final dp = (lat2 - lat1) * math.pi / 180;
  final dl = (lng2 - lng1) * math.pi / 180;
  final h = math.sin(dp / 2) * math.sin(dp / 2) +
      math.cos(p1) * math.cos(p2) * math.sin(dl / 2) * math.sin(dl / 2);
  return 2 * r * math.atan2(math.sqrt(h), math.sqrt(1 - h));
}

/// Writes the per-tick sensor log to a timestamped CSV and inserts a
/// beta_sessions row pointing at it. Returns the file path on success,
/// or null if the log was empty or any I/O step failed.
///
/// During the Advanced Scoring beta, [legacyScore] is the flat scoring
/// result and [advancedScore] is the pipeline result (null when the
/// toggle was off or the pipeline didn't run). Both are recorded in the
/// CSV's leading `# legacy_score=... advanced_score=...` comment so a
/// tester can diff them per trip without cross-referencing the DB.
/// The `score` column in `beta_sessions` receives the display score
/// (what the user saw on the summary), so the Beta screen's list shows
/// the same number everywhere in the app.
///
/// Two extra header comment lines are emitted alongside the score line
/// so offline analysis can self-diagnose without rebuilding the engine:
///   `# events_raw=… cluster_filtered=… phantom_filtered=… rescued=… final=…`
///   `# gap_count_total=… gap_count_over_5s=… gap_seconds_total=… gap_seconds_moving=…`
/// The events line tells you what the defense layers did. The gap line
/// tells you whether Android suspended the sensor pipeline mid-trip —
/// `gap_seconds_moving` is the load-bearing number (a long gap while
/// the car was moving is the Doze / sensor-throttle signature; a long
/// gap while stationary is a legitimate parking stop).
Future<String?> writeTripCsv({
  required List<SensorRow> log,
  required int displayScore,
  required int legacyScore,
  int? advancedScore,
  required int seconds,
  required int eventsRaw,
  required int eventsClusterFiltered,
  required int eventsPhantomFiltered,
  required int eventsRescued,
  required int eventsFinal,
  String permissionStamp = '',
  int? beaconFleetId,
  int? beaconVehicleId,
  int batteryStartPct = -1,
  int batteryEndPct = -1,
  bool batteryChargingAtEnd = false,
  int calibrationCount = 0,
  List<int> calibrationTimesSec = const [],
}) async {
  if (log.isEmpty) return null;
  try {
    final dir = await getApplicationDocumentsDirectory();
    final stamp = DateTime.now()
        .toIso8601String()
        .replaceAll(':', '-')
        .split('.')
        .first;
    final file = File('${dir.path}/trip_$stamp.csv');

    // Gap signature for the header — shared with the trip-summary
    // honesty note via computeGapStats so both agree on the numbers.
    final gaps = computeGapStats(log);
    final gapCountTotal = gaps.gapCountTotal;
    final gapCountOver5s = gaps.gapCountOver5s;
    final gapSecondsTotal = gaps.gapSecondsTotal;
    final gapSecondsMoving = gaps.gapSecondsMoving;

    final sb = StringBuffer()
      ..writeln('# legacy_score=$legacyScore '
          'advanced_score=${advancedScore ?? 'n/a'} '
          'display_score=$displayScore')
      ..writeln('# events_raw=$eventsRaw '
          'cluster_filtered=$eventsClusterFiltered '
          'phantom_filtered=$eventsPhantomFiltered '
          'rescued=$eventsRescued '
          'final=$eventsFinal')
      ..writeln('# gap_count_total=$gapCountTotal '
          'gap_count_over_5s=$gapCountOver5s '
          'gap_seconds_total=${gapSecondsTotal.toStringAsFixed(1)} '
          'gap_seconds_moving=${gapSecondsMoving.toStringAsFixed(1)}')
      // Preflight permission stamp captured at trip START (bgloc level,
      // whitelist, notifications, installer source, SDK). Makes every
      // drive self-documenting — the reliability config-vs-outcome
      // analysis must never again reconstruct permission state from
      // session notes. 'unknown' = capture failed or hadn't resolved.
      ..writeln(
          '# perms ${permissionStamp.isEmpty ? 'unknown' : permissionStamp}');
    // Battery telemetry — quantifies the media-keepalive power cost.
    // `drain` is start−end percent; `rate` is drain per hour, the
    // headline number for "is the keepalive too expensive?".
    // charging=true means the phone was plugged in at the end, so the
    // drain figure is not a clean discharge measurement. -1 = unknown.
    if (batteryStartPct >= 0 || batteryEndPct >= 0) {
      final drain = (batteryStartPct >= 0 && batteryEndPct >= 0)
          ? batteryStartPct - batteryEndPct
          : null;
      final hours = seconds / 3600.0;
      final rate = (drain != null && hours > 0)
          ? (drain / hours).toStringAsFixed(1)
          : 'n/a';
      sb.writeln('# battery start=$batteryStartPct% end=$batteryEndPct% '
          'drain=${drain ?? 'n/a'}% rate=$rate%/h '
          'charging=$batteryChargingAtEnd');
    }
    // Orientation calibration log — count includes the initial commit
    // at trip start, so count>1 means a mid-trip recalibration fired
    // (e.g. the phone was physically reoriented). `at` lists each
    // commit's second-offset from trip start.
    if (calibrationCount > 0) {
      sb.writeln('# calibrations count=$calibrationCount '
          'at=${calibrationTimesSec.join(',')}s');
    }
    // Beacon vehicle binding (prototype) — only written when a DriveIn
    // beacon was bound at trip start, so pre-beacon CSVs are unchanged.
    // Keeps the local artifact self-contained for pilot debugging:
    // (driver, vehicle, trip) is readable without backend access.
    if (beaconFleetId != null && beaconVehicleId != null) {
      sb.writeln('# vehicle fleet=$beaconFleetId vehicle=$beaconVehicleId');
    }
    // Six debug columns appended on 2026-05-17 so offline replay can
    // see what the engine actually used per sample:
    //   lat, lng         — GPS position (unlocks OSM-provider replay)
    //   gps_heading      — course-over-ground for turn corroboration
    //   osm_limit_kmh    — raw OSM lookup (blank when fallback used)
    //   eff_limit_kmh    — effective limit used for the speeding tick
    //   is_highway       — adaptive highway-mode flag (0/1)
    // Empty fields (blank between commas) mean "null at this sample".
    sb.writeln('timestamp_ms,accelX,accelY,accelZ,gyroZ,speed_kmh,relX,relY,'
        'lat,lng,gps_heading,osm_limit_kmh,eff_limit_kmh,is_highway,event');
    for (final r in log) {
      sb.write('${r.tsMs},');
      sb.write('${r.ax.toStringAsFixed(4)},');
      sb.write('${r.ay.toStringAsFixed(4)},');
      sb.write('${r.az.toStringAsFixed(4)},');
      sb.write('${r.gz.toStringAsFixed(4)},');
      sb.write('${r.speedKmh.toStringAsFixed(2)},');
      sb.write('${r.relX.toStringAsFixed(4)},');
      sb.write('${r.relY.toStringAsFixed(4)},');
      sb.write('${r.lat?.toStringAsFixed(6) ?? ''},');
      sb.write('${r.lng?.toStringAsFixed(6) ?? ''},');
      sb.write('${r.gpsHeading?.toStringAsFixed(2) ?? ''},');
      sb.write('${r.osmLimitKmh ?? ''},');
      sb.write('${r.effectiveLimitKmh},');
      sb.write('${r.isHighway ? 1 : 0},');
      sb.writeln(r.event);
    }
    await file.writeAsString(sb.toString());
    final csvPath = file.path;
    await DatabaseHelper.instance.insertBetaSession({
      'date': DateTime.now().toIso8601String(),
      'name': null,
      'file_path': csvPath,
      'score': displayScore,
      'advanced_score': advancedScore,
      'seconds': seconds,
      'row_count': log.length,
    });
    return csvPath;
  } catch (_) {
    return null;
  }
}
