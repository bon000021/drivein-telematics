// One-off demo runner: feeds a synthetic trip history through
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
  test('print insights across a synthetic trip history', () {
    // Synthetic data, shaped to exercise every analytic below:
    // morning/evening pairs over three weeks, a mix of clean and
    // event-heavy trips, and a poor final trip so the anomaly
    // check has something to flag.
    final trips = <TripSummary>[
      _t('2025-03-02T08:15:00', 88, 6.2, 62, 1, 0, 1, 0, 8),
      _t('2025-03-02T18:40:00', 95, 11.0, 78, 0, 0, 0, 0, 18),
      _t('2025-03-05T08:05:00', 72, 14.3, 91, 3, 2, 4, 0, 8),
      _t('2025-03-05T19:20:00', 84, 13.8, 84, 1, 1, 2, 0, 19),
      _t('2025-03-08T09:30:00', 91, 20.5, 96, 0, 1, 1, 0, 9),
      _t('2025-03-08T21:10:00', 66, 18.2, 104, 4, 3, 6, 0, 21),
      _t('2025-03-11T08:25:00', 79, 22.0, 88, 2, 2, 3, 0, 8),
      _t('2025-03-11T18:55:00', 87, 19.4, 92, 1, 0, 2, 0, 18),
      _t('2025-03-14T09:45:00', 100, 9.1, 70, 0, 0, 0, 0, 9),
      _t('2025-03-14T19:05:00', 74, 25.6, 108, 3, 4, 5, 0, 19),
      _t('2025-03-17T08:10:00', 82, 24.8, 99, 2, 1, 4, 0, 8),
      _t('2025-03-17T21:30:00', 61, 17.7, 112, 5, 6, 8, 0, 21),
      _t('2025-03-20T09:15:00', 90, 21.3, 86, 1, 0, 1, 0, 9),
      _t('2025-03-20T18:35:00', 77, 26.1, 101, 3, 2, 5, 0, 18),
      _t('2025-03-23T08:40:00', 85, 23.9, 94, 2, 1, 3, 0, 8),
      _t('2025-03-23T19:50:00', 43, 20.4, 118, 8, 11, 14, 1, 19),
    ];

    print('\n========================================');
    print('INSIGHTS ACROSS ${trips.length} SYNTHETIC TRIPS');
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
