import 'package:flutter_test/flutter_test.dart';

import 'package:drivein/core/scoring.dart';
import 'package:drivein/scoring/scoring_pipeline.dart';
import 'package:drivein/services/weather/weather_provider.dart';

import '../fixtures/fixture_loader.dart';
import '../services/mock_providers.dart';

/// Synthetic 1Hz GPS-only trip at a constant speed on a constant road
/// class. No accelerometer events, Normal-hour start so the context
/// multiplier is 1.0 and any speeding deduction reflects the raw
/// tier-1 configuration without amplification.
TripInput _buildSustainedSpeedingTrip({
  required int durationSeconds,
  required double speedKmh,
}) {
  final samples = <GpsSample>[
    for (int t = 0; t <= durationSeconds; t++)
      GpsSample(
        timestampMs: t * 1000,
        lat: 12.9,
        lng: 77.6,
        speedKmh: speedKmh,
        roadClass: 'primary',
      ),
  ];
  return TripInput(
    accelerometerSamples: const [],
    gpsSamples: samples,
    tripStartTime: DateTime(2026, 4, 18, 10, 0),
  );
}

ScoringPipeline _buildPipeline(
  LoadedFixture f, {
  ScoringConfig config = defaultScoringConfig,
  WeatherCondition? weatherOverride,
  bool nullSpeedLimits = false,
}) {
  final speedLimits = nullSpeedLimits
      ? MockSpeedLimitProvider() // returns null for everything
      : MockSpeedLimitProvider(byPoint: f.mockSpeedLimits);
  final weather =
      MockWeatherProvider(nextResponse: weatherOverride ?? f.mockWeather);
  return ScoringPipeline(
    speedLimitProvider: speedLimits,
    weatherProvider: weather,
    config: config,
  );
}

void main() {
  group('ScoringPipeline — clean trip fixture', () {
    test('clean_trip.json produces score 100 and zero events', () async {
      final f = loadTripFixture('clean_trip.json');
      final pipeline = _buildPipeline(f);

      final result = await pipeline.scoreTrip(f.input);

      expect(result.finalScore, f.expectedScore);
      expect(result.finalScore, 100);
      expect(result.brakingCount, 0);
      expect(result.accelerationCount, 0);
      expect(result.turnCount, 0);
      expect(result.speedingSeconds, 0);
      expect(result.contextLabel, 'Normal');
      expect(result.weather, WeatherCondition.clear);
    });
  });

  group('ScoringPipeline — messy trip fixture', () {
    test('messy_trip.json produces exactly the fixture expected score',
        () async {
      final f = loadTripFixture('messy_trip.json');
      final pipeline = _buildPipeline(f);

      final result = await pipeline.scoreTrip(f.input);

      // Exact equality: the pipeline is deterministic and integer-valued,
      // so any drift is a real regression. If this fails, reconcile the
      // fixture _comment arithmetic — do NOT widen the tolerance or
      // silently edit expectedScore to match pipeline output.
      expect(result.finalScore, f.expectedScore,
          reason: 'Pipeline output drifted from fixture expected score. '
              'finalScore=${result.finalScore} '
              'expected=${f.expectedScore} trace=${result.debugTrace}');
      expect(result.brakingCount, f.expectedBrakingCount);
      expect(result.accelerationCount, f.expectedAccelerationCount);
      expect(result.turnCount, f.expectedTurnCount);
      expect(result.speedingSeconds, f.expectedSpeedingSeconds);
      expect(result.contextLabel, 'Rush Hour');

      // Trace must be load-bearing: surface the multipliers and the
      // deduction totals so a future regression can be diagnosed from
      // test output alone, without re-instrumenting the pipeline.
      expect(result.debugTrace, containsPair('contextMultiplier', 1.2));
      expect(result.debugTrace, containsPair('weatherMultiplier', 1.0));
      expect(result.debugTrace, contains('rawDeductionsTotal'));
      expect(result.debugTrace, contains('appliedEventDeduction'));
      expect(result.debugTrace, contains('appliedSpeedDeduction'));
      // For a clear-weather Rush-Hour fixture the context and weather
      // multipliers collapse (round(2×1.2)=2, round(1×1.2)=1), so raw
      // and applied deduction totals happen to coincide — both equal
      // the drop from 100. If this ever diverges, the scoring math
      // stopped round-tripping and that's a real bug.
      expect(result.debugTrace['rawDeductionsTotal'],
          100 - f.expectedScore);
      expect(result.debugTrace['appliedDeductionsTotal'],
          100 - f.expectedScore);
    });

    test('raising nightMultiplier lowers the score for a night-shifted messy trip',
        () async {
      final f = loadTripFixture('messy_trip.json');

      // Shift trip start into the night window (>=22 or <5) so
      // nightMultiplier actually drives contextForHour.
      final nightStart = DateTime(2026, 4, 18, 23, 0);
      final nightInput = TripInput(
        accelerometerSamples: f.input.accelerometerSamples,
        gpsSamples: f.input.gpsSamples,
        tripStartTime: nightStart,
      );

      final baseline = await _buildPipeline(f).scoreTrip(nightInput);
      final harsher = await _buildPipeline(
        f,
        config: const ScoringConfig(nightMultiplier: 2.5),
      ).scoreTrip(nightInput);

      expect(baseline.contextLabel, 'Night Drive');
      expect(harsher.contextLabel, 'Night Drive');
      expect(harsher.finalScore, lessThan(baseline.finalScore),
          reason:
              'Higher nightMultiplier should deduct more. baseline=${baseline.finalScore} harsher=${harsher.finalScore}');
    });
  });

  group('ScoringPipeline — weather effect', () {
    test('rain scores strictly lower than clear, all else equal', () async {
      final f = loadTripFixture('messy_trip.json');
      final clear = await _buildPipeline(f,
              weatherOverride: WeatherCondition.clear)
          .scoreTrip(f.input);
      final rain = await _buildPipeline(f,
              weatherOverride: WeatherCondition.rain)
          .scoreTrip(f.input);

      expect(rain.weather, WeatherCondition.rain);
      expect(clear.weather, WeatherCondition.clear);
      expect(rain.finalScore, lessThan(clear.finalScore),
          reason:
              'Rain multiplier should amplify deductions. clear=${clear.finalScore} rain=${rain.finalScore}');

      // Clear weather must be the 1.0× baseline — identical to the
      // plain messy_trip run. Pins an accidental clear=1.01 etc.
      expect(clear.finalScore, f.expectedScore,
          reason:
              'Clear weather is expected to be the neutral 1.0 multiplier; '
              'any drift here means the default weather multipliers moved.');

      // Magnitude check tied to the configured rain multiplier. Rain
      // introduces a 1.15× weather factor on top of the 1.2× Rush Hour
      // context, giving effectiveMultiplier=1.38. Per-event deduction
      // becomes round(2×1.38)=3 (vs 2 clear); per-5s speed tick stays
      // at round(1×1.38)=1 because 1.38 still rounds down.
      //   events: 4 × 3 = 12
      //   speed:  9 × 1 =  9
      //   total:     21   → finalScore = 100 − 21 = 79.
      // If the rain multiplier moves, update BOTH the constant on
      // ScoringPipeline.defaultWeatherMultipliers AND the expected
      // magnitudes below. This test fails loudly if one changes without
      // the other.
      final rainMult =
          ScoringPipeline.defaultWeatherMultipliers[WeatherCondition.rain]!;
      expect(rainMult, 1.15,
          reason:
              'Rain multiplier default moved — recompute expected rain '
              'deduction (currently 21 for messy_trip) and update this '
              'test and the fixture comment.');
      expect(rain.debugTrace['weatherMultiplier'], rainMult);
      expect(rain.debugTrace['effectiveMultiplier'],
          closeTo(1.2 * rainMult, 1e-9));
      expect(100 - rain.finalScore, 21,
          reason:
              'Rain deduction magnitude drifted. rain=${rain.finalScore} '
              'trace=${rain.debugTrace}');
    });
  });

  group('ScoringPipeline — pathological inputs', () {
    test(
        'sustained low-level speeding does not crash the score below a floor',
        () async {
      // Driver does 55 in a 50 zone for 10 minutes at a Normal-hour
      // start (no context multiplier boost): 600s of tier-1 speeding.
      // Without a per-trip cap:
      //   600s / 5s-per-tick = 120 ticks × round(1 × 1.0) = 120 pts raw.
      // That clamps the score to 0 — a single low-level speeding stretch
      // should NOT be able to tank a trip. If this fails, the expected
      // remediation is a per-trip speeding-deduction cap
      // (ScoringConfig.maxSpeedingDeductionPerTrip, default 30), not a
      // weakening of this assertion.
      final input = _buildSustainedSpeedingTrip(
        durationSeconds: 600,
        speedKmh: 55,
      );
      final pipeline = ScoringPipeline(
        speedLimitProvider: MockSpeedLimitProvider(defaultLimit: 50),
        weatherProvider:
            MockWeatherProvider(nextResponse: WeatherCondition.clear),
      );

      final result = await pipeline.scoreTrip(input);

      expect(result.finalScore, greaterThanOrEqualTo(40),
          reason:
              'Tier-1 speeding alone should not be able to tank the score '
              'below 40/100. Current score=${result.finalScore} '
              'trace=${result.debugTrace}. Add a per-trip speeding cap to '
              'ScoringConfig.maxSpeedingDeductionPerTrip rather than '
              'weakening this assertion.');
    });
  });

  group('ScoringPipeline — speed-limit fallback', () {
    test(
        'provider returning null for every point falls back to road-class '
        'defaults and does not crash', () async {
      final f = loadTripFixture('messy_trip.json');
      final pipeline = _buildPipeline(f, nullSpeedLimits: true);

      final result = await pipeline.scoreTrip(f.input);

      // messy_trip samples all declare roadClass='primary' (default 80).
      // 55 km/h < 80, so speeding should vanish — but event deductions
      // (3 brakes + 1 accel) still apply. Assertion here is "didn't
      // crash" + "speeding fell away once the limit ceiling rose".
      expect(result.finalScore, greaterThan(f.expectedScore));
      expect(result.speedingSeconds, 0);
      expect(result.brakingCount, 3);
      expect(result.accelerationCount, 1);
    });
  });
}
