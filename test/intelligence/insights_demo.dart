// One-off demo runner: feeds the 16 beta trips' summary data through
// lib/intelligence/trends.dart and prints the resulting insights to
// stdout. Run with:
//   flutter test test/intelligence/insights_demo.dart
// then check the test output for the printed insights.
//
// Not a real test — there's a single `test()` block that always passes
// after printing. Lives here so it has package-import access to the
// analytics module. Delete or move to scripts/ if it gets in the way.

import 'package:flutter_test/flutter_test.dart';
import 'package:drivein/intelligence/trends.dart';

void main() {
  test('print insights across all 16 beta trips', () {
    // Trip data extracted from CSV headers (legacy_score) +
    // observed raw event counts. Distance/maxSpeed/hour come from
    // the earlier analysis runs.
    final trips = <TripSummary>[
      _t('2026-05-07T18:31:42', 70, 0.0, 0, 0, 2, 0, 1, 18),
      _t('2026-05-07T19:04:17', 100, 9.5, 18, 0, 0, 0, 0, 19),
      _t('2026-05-10T21:17:40', 97, 7.4, 97, 0, 0, 2, 0, 21),
      _t('2026-05-10T21:36:10', 29, 10.4, 86, 7, 16, 5, 2, 21),
      _t('2026-05-14T19:56:52', 40, 26.9, 98, 5, 1, 2, 1, 19),
      _t('2026-05-15T10:08:28', 70, 26.9, 106, 0, 0, 0, 0, 10),
      _t('2026-05-17T13:41:35', 68, 23.5, 97, 0, 3, 5, 0, 13),
      _t('2026-05-17T15:14:17', 70, 24.7, 85, 0, 2, 1, 0, 15),
      _t('2026-05-17T18:58:08', 100, 12.9, 98, 0, 0, 0, 0, 18),
      _t('2026-05-17T21:17:37', 100, 12.9, 107, 1, 1, 0, 0, 21),
      _t('2026-05-18T10:28:12', 79, 27.7, 115, 15, 3, 2, 0, 10),
      _t('2026-05-18T19:10:24', 80, 29.4, 103, 0, 0, 0, 0, 19),
      _t('2026-05-20T10:33:19', 68, 28.8, 115, 11, 5, 9, 0, 10),
      _t('2026-05-20T19:22:29', 84, 28.5, 103, 2, 8, 10, 0, 19),
      _t('2026-05-21T10:52:17', 61, 28.8, 115, 12, 25, 30, 0, 10),
      _t('2026-05-21T19:13:33', 69, 27.2, 108, 13, 0, 14, 0, 19),
    ];

    print('\n========================================');
    print('INSIGHTS ACROSS ALL ${trips.length} BETA TRIPS');
    print('========================================\n');

    final summary = computeScoreSummary(trips);
    print('─── SCORE SUMMARY ───');
    print('  Trips:    ${summary.count}');
    print('  Mean:     ${summary.mean.toStringAsFixed(1)}');
    print('  Median:   ${summary.median.toStringAsFixed(1)}');
    print('  Stddev:   ${summary.stddev.toStringAsFixed(1)}');
    print('  Min/Max:  ${summary.min} / ${summary.max}');
    print('  Total:    ${summary.totalDistanceKm.toStringAsFixed(1)} km, '
        '${(summary.totalSeconds / 60).toStringAsFixed(0)} min driving\n');

    final trend = computeScoreTrend(trips);
    print('─── TREND ───');
    print('  Direction: ${trend.direction.name}');
    print('  Slope:     ${trend.slopePerTrip.toStringAsFixed(2)} pts/trip');
    print('  Samples:   ${trend.sampleCount}\n');

    final rates = computeEventRates(trips);
    print('─── EVENT RATES (per 100 km) ───');
    print('  Brakes:  ${rates.brakesPer100Km.toStringAsFixed(2)}');
    print('  Accels:  ${rates.accelsPer100Km.toStringAsFixed(2)}');
    print('  Turns:   ${rates.turnsPer100Km.toStringAsFixed(2)}');
    print('  Crashes: ${rates.crashesPer100Km.toStringAsFixed(2)}\n');

    final tod = computeTimeOfDayPattern(trips);
    print('─── TIME-OF-DAY PATTERN ───');
    if (tod.bestHour == null) {
      print('  Insufficient distinct hours (${tod.sampleHours} qualified)');
    } else {
      print('  Best hour:  ${tod.bestHour}:00 (avg ${tod.bestHourAvgScore.toStringAsFixed(1)})');
      print('  Worst hour: ${tod.worstHour}:00 (avg ${tod.worstHourAvgScore.toStringAsFixed(1)})');
      print('  Qualified hours: ${tod.sampleHours}');
    }
    print('');

    final mostRecent = trips.reduce((a, b) => a.date.isAfter(b.date) ? a : b);
    final history = trips.where((t) => t.date != mostRecent.date).toList();
    final anomaly = detectScoreAnomaly(history, mostRecent);
    print('─── MOST-RECENT-TRIP ANOMALY CHECK ───');
    print('  Trip:       ${mostRecent.date.toIso8601String().substring(0, 16)}');
    print('  Score:      ${mostRecent.score}');
    print('  Z-score:    ${anomaly.zScore.toStringAsFixed(2)}');
    print('  Severity:   ${anomaly.severity.name}');
    print('  Direction:  ${anomaly.aboveBaseline ? "above baseline" : "below baseline"}\n');

    print('─── COACHING INSIGHTS (priority-sorted) ───');
    final insights = summarizeForDriver(trips);
    if (insights.isEmpty) {
      print('  (no insights generated)');
    } else {
      for (final ins in insights) {
        print('  [P${ins.priority.toString().padLeft(3)}] ${ins.headline}');
        if (ins.detail != null) print('         ${ins.detail}');
      }
    }
    print('\n========================================\n');

    expect(true, isTrue);
  });
}

TripSummary _t(
  String iso,
  int score,
  double dist,
  double maxSpd,
  int brakes,
  int accels,
  int turns,
  int crashes,
  int hour,
) =>
    TripSummary(
      date: DateTime.parse(iso),
      score: score,
      seconds: (dist / 50.0 * 3600).round(), // approx, ~50 km/h avg
      distanceKm: dist,
      maxSpeed: maxSpd,
      harshBraking: brakes,
      harshAccel: accels,
      sharpTurns: turns,
      speedingCount: 0,
      crashCount: crashes,
      smoothnessScore: 100,
      speedScore: 100,
      contextScore: 100,
      consistencyScore: 100,
      tripHour: hour,
      contextLabel: 'Normal',
      speedingSeconds: 0,
    );
