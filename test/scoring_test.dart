import 'package:flutter_test/flutter_test.dart';
import 'package:drivein/core/scoring.dart';

void main() {
  group('contextForHour', () {
    test('night window includes 22:00 and 04:59', () {
      expect(contextForHour(22).label, 'Night Drive');
      expect(contextForHour(23).label, 'Night Drive');
      expect(contextForHour(0).label, 'Night Drive');
      expect(contextForHour(4).label, 'Night Drive');
      expect(contextForHour(22).multiplier, 1.5);
    });

    test('rush hour windows (morning 8-9, evening 17-19)', () {
      expect(contextForHour(8).label, 'Rush Hour');
      expect(contextForHour(9).label, 'Rush Hour');
      expect(contextForHour(17).label, 'Rush Hour');
      expect(contextForHour(19).label, 'Rush Hour');
      expect(contextForHour(8).multiplier, 1.2);
    });

    test('boundary exits: 5, 10, 20 are Normal', () {
      expect(contextForHour(5).label, 'Normal');
      expect(contextForHour(10).label, 'Normal');
      expect(contextForHour(20).label, 'Normal');
      expect(contextForHour(12).multiplier, 1.0);
    });

    test('honours a custom config', () {
      const cfg = ScoringConfig(nightMultiplier: 2.0);
      expect(contextForHour(23, cfg).multiplier, 2.0);
    });
  });

  group('speedingBaseDeduction', () {
    test('zero or negative over → 0', () {
      expect(speedingBaseDeduction(0), 0);
      expect(speedingBaseDeduction(-5), 0);
    });

    test('boundary: exactly 10 km/h over is tier 1', () {
      expect(speedingBaseDeduction(10), 1);
    });

    test('just past 10 → tier 2', () {
      expect(speedingBaseDeduction(10.0001), 2);
    });

    test('boundary: exactly 25 km/h over is tier 2', () {
      expect(speedingBaseDeduction(25), 2);
    });

    test('just past 25 → tier 3', () {
      expect(speedingBaseDeduction(25.0001), 4);
      expect(speedingBaseDeduction(100), 4);
    });

    test('honours a custom config', () {
      const cfg = ScoringConfig(
        speedingTier1Cutoff: 5,
        speedingTier1Deduction: 10,
      );
      expect(speedingBaseDeduction(5, cfg), 10);
      expect(speedingBaseDeduction(6, cfg), 2);
    });
  });

  group('consistencyScoreFromHistory (sample stddev)', () {
    test('empty → top score', () {
      expect(consistencyScoreFromHistory([]), 100);
    });

    test('fewer than min samples → top score', () {
      expect(consistencyScoreFromHistory([50]), 100);
      expect(consistencyScoreFromHistory([50, 90]), 100);
    });

    test('three identical values → stddev 0 → top score', () {
      expect(consistencyScoreFromHistory([80, 80, 80]), 100);
    });

    test('boundary: sample stddev exactly 5 → top score', () {
      // [95, 100, 105]: sample variance = (25+0+25)/2 = 25, stddev = 5.
      expect(consistencyScoreFromHistory([95, 100, 105]), 100);
    });

    test('boundary: sample stddev exactly 15 → mid score', () {
      // [85, 100, 115]: sample variance = (225+0+225)/2 = 225, stddev = 15.
      expect(consistencyScoreFromHistory([85, 100, 115]), 85);
    });

    test('high variance → low score', () {
      expect(consistencyScoreFromHistory([40, 100, 60, 95, 30]), 60);
    });

    test('monotonically non-increasing as variance grows', () {
      final low = consistencyScoreFromHistory([98, 100, 102]);
      final mid = consistencyScoreFromHistory([85, 100, 115]);
      final high = consistencyScoreFromHistory([40, 100, 60]);
      expect(low >= mid, isTrue);
      expect(mid >= high, isTrue);
    });

    test('honours a custom min-samples config', () {
      const cfg = ScoringConfig(consistencyMinSamples: 5);
      // 3 samples with real variance would score <100 under defaults, but
      // the stricter min-samples threshold short-circuits to top.
      expect(consistencyScoreFromHistory([40, 100, 60], cfg), 100);
    });
  });

  group('buildTripFeedback', () {
    test('all zero events → clean trip', () {
      final msg = buildTripFeedback(
        brakingCount: 0,
        accelerationCount: 0,
        turnCount: 0,
        speedingSeconds: 0,
        contextLabel: 'Normal',
      );
      expect(msg, contains('Clean trip'));
    });

    test('single braking event uses singular phrasing', () {
      final msg = buildTripFeedback(
        brakingCount: 1,
        accelerationCount: 0,
        turnCount: 0,
        speedingSeconds: 0,
        contextLabel: 'Normal',
      );
      expect(msg, contains('You braked hard once'));
      expect(msg, isNot(contains('1 times')));
    });

    test('multiple braking events uses plural phrasing', () {
      final msg = buildTripFeedback(
        brakingCount: 3,
        accelerationCount: 0,
        turnCount: 0,
        speedingSeconds: 0,
        contextLabel: 'Normal',
      );
      expect(msg, contains('3 times'));
    });

    test('speeding-only trip renders the seconds', () {
      final msg = buildTripFeedback(
        brakingCount: 0,
        accelerationCount: 0,
        turnCount: 0,
        speedingSeconds: 30,
        contextLabel: 'Normal',
      );
      expect(msg, contains('30s above the speed limit'));
    });

    test('30s speeding (weight 6) beats 2 braking events (weight 2)', () {
      final msg = buildTripFeedback(
        brakingCount: 2,
        accelerationCount: 0,
        turnCount: 0,
        speedingSeconds: 30,
        contextLabel: 'Normal',
      );
      expect(msg, contains('speed limit'));
    });

    test('tied issues → primary is one of the tied candidates', () {
      final msg = buildTripFeedback(
        brakingCount: 2,
        accelerationCount: 2,
        turnCount: 0,
        speedingSeconds: 0,
        contextLabel: 'Normal',
      );
      final picksBraking = msg.contains('braked hard');
      final picksAccel = msg.contains('acceleration was aggressive');
      expect(picksBraking || picksAccel, isTrue);
    });

    test('night context appends the night suffix', () {
      final msg = buildTripFeedback(
        brakingCount: 1,
        accelerationCount: 0,
        turnCount: 0,
        speedingSeconds: 0,
        contextLabel: 'Night Drive',
      );
      expect(msg, contains('Night driving amplifies'));
    });

    test('rush hour context appends the rush suffix', () {
      final msg = buildTripFeedback(
        brakingCount: 1,
        accelerationCount: 0,
        turnCount: 0,
        speedingSeconds: 0,
        contextLabel: 'Rush Hour',
      );
      expect(msg, contains('Rush-hour'));
    });

    test('unknown locale falls back to English', () {
      final msg = buildTripFeedback(
        brakingCount: 0,
        accelerationCount: 0,
        turnCount: 0,
        speedingSeconds: 0,
        contextLabel: 'Normal',
        locale: 'hi',
      );
      expect(msg, contains('Clean trip'));
    });

    test('custom speedingSecondsPerEvent shifts the tie-breaker', () {
      // With per-event=10, 15s speeding weighs 1.5; braking=2 should win.
      const cfg = ScoringConfig(speedingSecondsPerEvent: 10);
      final msg = buildTripFeedback(
        brakingCount: 2,
        accelerationCount: 0,
        turnCount: 0,
        speedingSeconds: 15,
        contextLabel: 'Normal',
        config: cfg,
      );
      expect(msg, contains('braked hard'));
    });
  });

  group('applySpeedingSoftCap', () {
    // Defaults: tier1=20, tier2=35, hardCap=15.
    // hardCap (15) sits BELOW tier1 (20) — the cap applies on every
    // path so a low ceiling actually constrains the linear zone.
    test('below the hard cap applies at 100%', () {
      expect(applySpeedingSoftCap(0), 0);
      expect(applySpeedingSoftCap(10), 10);
      expect(applySpeedingSoftCap(15), 15);
    });

    test('caps anything above 15 at the hard ceiling under defaults', () {
      // hardCap=15 < tier1=20, so the linear-zone return is clamped.
      expect(applySpeedingSoftCap(16), 15);
      expect(applySpeedingSoftCap(20), 15);
      expect(applySpeedingSoftCap(25), 15);
      expect(applySpeedingSoftCap(35), 15);
      expect(applySpeedingSoftCap(50), 15);
      expect(applySpeedingSoftCap(500), 15);
    });

    test('soft-cap curve shape with the legacy-style hardCap=55 config', () {
      // Pin the curve itself (independent of the new low default cap)
      // so future hardCap tweaks don't accidentally distort tier slopes.
      const cfg = ScoringConfig(
        speedingSoftCapTier1: 20,
        speedingSoftCapTier2: 35,
        speedingHardCap: 55,
      );
      // raw 25 = 20 (full) + 5/2 = 22
      expect(applySpeedingSoftCap(25, cfg), 22);
      // raw 30 = 20 + 10/2 = 25
      expect(applySpeedingSoftCap(30, cfg), 25);
      // raw 35 = 20 + 15/2 = 27
      expect(applySpeedingSoftCap(35, cfg), 27);
      // raw 50 = 20 + 7 + (50-35)/4 = 30
      expect(applySpeedingSoftCap(50, cfg), 30);
      // raw 100 = 20 + 7 + 65/4 = 43
      expect(applySpeedingSoftCap(100, cfg), 43);
      // hard ceiling
      expect(applySpeedingSoftCap(500, cfg), 55);
    });

    test('honours a custom config', () {
      const cfg = ScoringConfig(
        speedingSoftCapTier1: 10,
        speedingSoftCapTier2: 20,
        speedingHardCap: 40,
      );
      // raw 5 ≤ tier1 → 5
      expect(applySpeedingSoftCap(5, cfg), 5);
      // raw 15 = 10 + 5/2 = 12
      expect(applySpeedingSoftCap(15, cfg), 12);
      // raw 30 = 10 + 5 (= 10/2) + 10/4 = 17
      expect(applySpeedingSoftCap(30, cfg), 17);
      // raw 1000 capped at 40
      expect(applySpeedingSoftCap(1000, cfg), 40);
    });

    test('soft cap is monotonic (more raw → never less effective)', () {
      int last = -1;
      for (int r = 0; r <= 200; r++) {
        final v = applySpeedingSoftCap(r);
        expect(v >= last, isTrue, reason: 'monotonicity broke at raw=$r');
        last = v;
      }
    });
  });
}
