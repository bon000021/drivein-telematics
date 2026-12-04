// Unit tests for the per-driver analytics module. Pure-function coverage
// — no Flutter, no async, no I/O. Fixtures construct TripSummary
// instances directly; we don't go through the SQLite layer because the
// analytics functions don't depend on it.

import 'package:flutter_test/flutter_test.dart';
import 'package:drivein/intelligence/trends.dart';

TripSummary _t({
  required DateTime date,
  required int score,
  double distanceKm = 10.0,
  int seconds = 600,
  int harshBraking = 0,
  int harshAccel = 0,
  int sharpTurns = 0,
  int crashCount = 0,
  int tripHour = 12,
}) =>
    TripSummary(
      date: date,
      score: score,
      seconds: seconds,
      distanceKm: distanceKm,
      maxSpeed: 50.0,
      harshBraking: harshBraking,
      harshAccel: harshAccel,
      sharpTurns: sharpTurns,
      speedingCount: 0,
      crashCount: crashCount,
      smoothnessScore: 100,
      speedScore: 100,
      contextScore: 100,
      consistencyScore: 100,
      tripHour: tripHour,
      contextLabel: 'Normal',
      speedingSeconds: 0,
    );

void main() {
  group('computeScoreSummary', () {
    test('empty list → zero summary', () {
      final s = computeScoreSummary([]);
      expect(s.count, 0);
      expect(s.mean, 0);
      expect(s.median, 0);
      expect(s.stddev, 0);
    });

    test('single trip → mean/median = score, stddev = 0', () {
      final s = computeScoreSummary([
        _t(date: DateTime(2026, 5, 1), score: 80),
      ]);
      expect(s.count, 1);
      expect(s.mean, 80);
      expect(s.median, 80);
      expect(s.stddev, 0);
      expect(s.min, 80);
      expect(s.max, 80);
    });

    test('multiple trips → correct mean, median, min/max', () {
      final s = computeScoreSummary([
        _t(date: DateTime(2026, 5, 1), score: 70),
        _t(date: DateTime(2026, 5, 2), score: 80),
        _t(date: DateTime(2026, 5, 3), score: 90),
        _t(date: DateTime(2026, 5, 4), score: 100),
      ]);
      expect(s.count, 4);
      expect(s.mean, 85);
      // Even count → average of two middles: (80+90)/2
      expect(s.median, 85);
      expect(s.min, 70);
      expect(s.max, 100);
    });

    test('odd count median = middle value', () {
      final s = computeScoreSummary([
        _t(date: DateTime(2026, 5, 1), score: 70),
        _t(date: DateTime(2026, 5, 2), score: 80),
        _t(date: DateTime(2026, 5, 3), score: 100),
      ]);
      expect(s.median, 80);
    });

    test('aggregates total distance and seconds', () {
      final s = computeScoreSummary([
        _t(date: DateTime(2026, 5, 1), score: 80, distanceKm: 5, seconds: 300),
        _t(date: DateTime(2026, 5, 2), score: 80, distanceKm: 7, seconds: 420),
      ]);
      expect(s.totalDistanceKm, 12);
      expect(s.totalSeconds, 720);
    });
  });

  group('computeScoreTrend', () {
    test('fewer than minSamples → insufficient', () {
      final r = computeScoreTrend([
        _t(date: DateTime(2026, 5, 1), score: 80),
        _t(date: DateTime(2026, 5, 2), score: 90),
      ]);
      expect(r.direction, TrendDirection.insufficient);
    });

    test('strictly increasing scores → improving', () {
      final r = computeScoreTrend([
        _t(date: DateTime(2026, 5, 1), score: 70),
        _t(date: DateTime(2026, 5, 2), score: 80),
        _t(date: DateTime(2026, 5, 3), score: 90),
        _t(date: DateTime(2026, 5, 4), score: 100),
      ]);
      expect(r.direction, TrendDirection.improving);
      expect(r.slopePerTrip, closeTo(10.0, 0.001));
    });

    test('strictly decreasing scores → degrading', () {
      final r = computeScoreTrend([
        _t(date: DateTime(2026, 5, 1), score: 100),
        _t(date: DateTime(2026, 5, 2), score: 90),
        _t(date: DateTime(2026, 5, 3), score: 80),
        _t(date: DateTime(2026, 5, 4), score: 70),
      ]);
      expect(r.direction, TrendDirection.degrading);
      expect(r.slopePerTrip, closeTo(-10.0, 0.001));
    });

    test('flat scores → stable', () {
      final r = computeScoreTrend([
        _t(date: DateTime(2026, 5, 1), score: 85),
        _t(date: DateTime(2026, 5, 2), score: 85),
        _t(date: DateTime(2026, 5, 3), score: 85),
      ]);
      expect(r.direction, TrendDirection.stable);
      expect(r.slopePerTrip, closeTo(0.0, 0.001));
    });

    test('jitter within dead band → stable', () {
      // ±1 point alternating shouldn't read as a trend
      final r = computeScoreTrend([
        _t(date: DateTime(2026, 5, 1), score: 85),
        _t(date: DateTime(2026, 5, 2), score: 84),
        _t(date: DateTime(2026, 5, 3), score: 86),
        _t(date: DateTime(2026, 5, 4), score: 85),
      ]);
      expect(r.direction, TrendDirection.stable);
    });

    test('order-independent: function sorts internally', () {
      final r1 = computeScoreTrend([
        _t(date: DateTime(2026, 5, 4), score: 100),
        _t(date: DateTime(2026, 5, 1), score: 70),
        _t(date: DateTime(2026, 5, 3), score: 90),
        _t(date: DateTime(2026, 5, 2), score: 80),
      ]);
      final r2 = computeScoreTrend([
        _t(date: DateTime(2026, 5, 1), score: 70),
        _t(date: DateTime(2026, 5, 2), score: 80),
        _t(date: DateTime(2026, 5, 3), score: 90),
        _t(date: DateTime(2026, 5, 4), score: 100),
      ]);
      expect(r1.slopePerTrip, closeTo(r2.slopePerTrip, 0.001));
    });
  });

  group('computeEventRates', () {
    test('empty → zero rates', () {
      final r = computeEventRates([]);
      expect(r.brakesPer100Km, 0);
      expect(r.accelsPer100Km, 0);
    });

    test('per-100-km math: 2 brakes over 50 km = 4.0', () {
      final r = computeEventRates([
        _t(date: DateTime(2026, 5, 1), score: 80, distanceKm: 25, harshBraking: 1),
        _t(date: DateTime(2026, 5, 2), score: 80, distanceKm: 25, harshBraking: 1),
      ]);
      expect(r.brakesPer100Km, closeTo(4.0, 0.001));
    });

    test('zero distance trips → zero rates (no divide-by-zero)', () {
      final r = computeEventRates([
        _t(date: DateTime(2026, 5, 1), score: 80, distanceKm: 0.0, harshBraking: 5),
      ]);
      expect(r.brakesPer100Km, 0);
    });
  });

  group('computeTimeOfDayPattern', () {
    test('insufficient distinct hours → null best/worst', () {
      final r = computeTimeOfDayPattern([
        _t(date: DateTime(2026, 5, 1), score: 80, tripHour: 9),
        _t(date: DateTime(2026, 5, 2), score: 85, tripHour: 9),
      ]);
      expect(r.bestHour, null);
      expect(r.worstHour, null);
    });

    test('identifies best/worst hour buckets', () {
      // Hour 9: avg 85 (90 and 80); Hour 18: avg 70 (75 and 65)
      final r = computeTimeOfDayPattern([
        _t(date: DateTime(2026, 5, 1), score: 90, tripHour: 9),
        _t(date: DateTime(2026, 5, 2), score: 80, tripHour: 9),
        _t(date: DateTime(2026, 5, 3), score: 75, tripHour: 18),
        _t(date: DateTime(2026, 5, 4), score: 65, tripHour: 18),
      ]);
      expect(r.bestHour, 9);
      expect(r.bestHourAvgScore, 85);
      expect(r.worstHour, 18);
      expect(r.worstHourAvgScore, 70);
    });

    test('requires ≥2 trips per hour for that hour to qualify', () {
      // Hour 9 has 2 trips (qualifies); Hour 5 has 1 (doesn't); Hour 18 has 2.
      final r = computeTimeOfDayPattern([
        _t(date: DateTime(2026, 5, 1), score: 100, tripHour: 5),
        _t(date: DateTime(2026, 5, 2), score: 80, tripHour: 9),
        _t(date: DateTime(2026, 5, 3), score: 78, tripHour: 9),
        _t(date: DateTime(2026, 5, 4), score: 60, tripHour: 18),
        _t(date: DateTime(2026, 5, 5), score: 65, tripHour: 18),
      ]);
      // Hour 5 has avg 100 but only 1 trip → should not be bestHour
      expect(r.bestHour, isNot(5));
    });
  });

  group('detectScoreAnomaly', () {
    test('insufficient history → insufficient', () {
      final r = detectScoreAnomaly(
        [
          _t(date: DateTime(2026, 5, 1), score: 80),
          _t(date: DateTime(2026, 5, 2), score: 82),
        ],
        _t(date: DateTime(2026, 5, 3), score: 95),
      );
      expect(r.severity, AnomalySeverity.none); // < 3 history samples
    });

    test('strong negative anomaly when current is much worse', () {
      final history = List.generate(
          6,
          (i) => _t(
              date: DateTime(2026, 5, 1).add(Duration(days: i)),
              score: 85 + (i.isEven ? 1 : -1)));
      final current = _t(date: DateTime(2026, 5, 10), score: 40);
      final r = detectScoreAnomaly(history, current);
      expect(r.severity, AnomalySeverity.strong);
      expect(r.aboveBaseline, false);
    });

    test('strong positive anomaly when current is much better', () {
      final history = List.generate(
          6,
          (i) => _t(
              date: DateTime(2026, 5, 1).add(Duration(days: i)),
              score: 55 + (i.isEven ? 1 : -1)));
      final current = _t(date: DateTime(2026, 5, 10), score: 99);
      final r = detectScoreAnomaly(history, current);
      expect(r.severity, AnomalySeverity.strong);
      expect(r.aboveBaseline, true);
    });

    test('within dead band when current is normal', () {
      final history = List.generate(
          6,
          (i) => _t(
              date: DateTime(2026, 5, 1).add(Duration(days: i)),
              score: 80 + i));
      final current = _t(date: DateTime(2026, 5, 10), score: 82);
      final r = detectScoreAnomaly(history, current);
      expect(r.severity, AnomalySeverity.none);
    });
  });

  group('summarizeForDriver', () {
    test('empty history → no insights', () {
      expect(summarizeForDriver([]), isEmpty);
    });

    test('improving trend produces an insight', () {
      final insights = summarizeForDriver([
        _t(date: DateTime(2026, 5, 1), score: 70),
        _t(date: DateTime(2026, 5, 2), score: 80),
        _t(date: DateTime(2026, 5, 3), score: 90),
        _t(date: DateTime(2026, 5, 4), score: 95),
      ]);
      expect(insights.any((i) => i.headline.contains('improving')), isTrue);
    });

    test('sorted by priority descending', () {
      final insights = summarizeForDriver(List.generate(
          8,
          (i) => _t(
              date: DateTime(2026, 5, 1).add(Duration(days: i)),
              score: 80,
              harshBraking: 1,
              distanceKm: 5)));
      for (int i = 1; i < insights.length; i++) {
        expect(insights[i].priority <= insights[i - 1].priority, isTrue,
            reason: 'priorities not sorted descending');
      }
    });
  });

  group('TripSummary.fromRow', () {
    test('parses a typical trips-table row', () {
      final t = TripSummary.fromRow({
        'date': '2026-05-21T10:52:17.000',
        'score': 61,
        'seconds': 1880,
        'distance_km': 28.8,
        'max_speed': 115.4,
        'harsh_braking': 12,
        'harsh_accel': 25,
        'sharp_turns': 30,
        'speeding_count': 5,
        'crash_count': 0,
        'smoothness_score': 65,
        'speed_score': 70,
        'context_score': 100,
        'consistency_score': 80,
        'trip_hour': 10,
        'contextlabelText': 'Normal',
        'speeding_seconds': 120,
      });
      expect(t.score, 61);
      expect(t.distanceKm, 28.8);
      expect(t.harshBraking, 12);
      expect(t.tripHour, 10);
    });

    test('tolerates missing optional fields (older-schema trips)', () {
      // Older trips might not have all the v4 sub-score columns
      final t = TripSummary.fromRow({
        'date': '2026-01-01T00:00:00.000',
        'score': 80,
        'seconds': 600,
        'distance_km': 10.0,
        'max_speed': 50.0,
        'harsh_braking': 0,
        'harsh_accel': 0,
        'sharp_turns': 0,
        'speeding_count': 0,
        'crash_count': 0,
      });
      expect(t.score, 80);
      expect(t.smoothnessScore, 100); // default
      expect(t.tripHour, 12); // default
    });
  });
}
