// Orchestration layer that turns a fixed [TripInput] (accelerometer + GPS
// samples) into a [TripScore] by:
//   1. resolving trip-start context via [contextForHour];
//   2. fetching weather once for the first GPS sample;
//   3. looking up speed limits per GPS point via [SpeedLimitProvider];
//   4. detecting harsh-event ticks from the accelerometer stream;
//   5. applying event + speeding deductions through the pure functions in
//      [core/scoring.dart].
//
// This class is the regression harness for every future scoring change. It
// must NOT duplicate scoring math: any deduction rule lives either in
// [core/scoring.dart] (pure) or inline in this file and is mirrored from
// [trip_engine.dart]. When trip_engine's live logic drifts from this
// orchestration, fixture tests in test/scoring/ will flag it.
//
// Currently this class is test-only — no production code path constructs
// it. See test/scoring/scoring_pipeline_test.dart for usage.

import '../core/scoring.dart';
import '../services/speed_limit/speed_limit_provider.dart';
import '../services/weather/weather_provider.dart';

/// One accelerometer reading. `y` is the forward axis by convention in
/// fixtures: positive = deceleration (braking), negative = acceleration.
/// `x` is the lateral axis, used with gyro rate for turn detection.
class AccelerometerSample {
  final int timestampMs;
  final double x;
  final double y;
  final double z;
  const AccelerometerSample({
    required this.timestampMs,
    required this.x,
    required this.y,
    required this.z,
  });

  factory AccelerometerSample.fromJson(Map<String, dynamic> j) =>
      AccelerometerSample(
        timestampMs: j['timestampMs'] as int,
        x: (j['x'] as num).toDouble(),
        y: (j['y'] as num).toDouble(),
        z: (j['z'] as num).toDouble(),
      );
}

/// One GPS fix plus optional yaw rate. `roadClass` is the OSM `highway=`
/// tag value when the fixture wants to exercise the road-class fallback
/// path (provider returns null → look up
/// [ScoringConfig.roadClassSpeedDefaultsKmh]).
class GpsSample {
  final int timestampMs;
  final double lat;
  final double lng;
  final double speedKmh;
  final double gyroZ;
  final String? roadClass;
  const GpsSample({
    required this.timestampMs,
    required this.lat,
    required this.lng,
    required this.speedKmh,
    this.gyroZ = 0.0,
    this.roadClass,
  });

  factory GpsSample.fromJson(Map<String, dynamic> j) => GpsSample(
        timestampMs: j['timestampMs'] as int,
        lat: (j['lat'] as num).toDouble(),
        lng: (j['lng'] as num).toDouble(),
        speedKmh: (j['speedKmh'] as num).toDouble(),
        gyroZ: (j['gyroZ'] as num?)?.toDouble() ?? 0.0,
        roadClass: j['roadClass'] as String?,
      );
}

class TripInput {
  final List<AccelerometerSample> accelerometerSamples;
  final List<GpsSample> gpsSamples;
  final DateTime tripStartTime;
  const TripInput({
    required this.accelerometerSamples,
    required this.gpsSamples,
    required this.tripStartTime,
  });
}

/// One detected harsh event. `peakG` is the axis reading that tripped the
/// threshold — the integration point for Phase 1 severity-weighted
/// scoring. Today all events contribute the same base deduction; later
/// this will be scaled by how far past the threshold they were.
class DetectedEvent {
  final String type; // 'braking' | 'acceleration' | 'turn'
  final int timestampMs;
  final double peakG;
  const DetectedEvent({
    required this.type,
    required this.timestampMs,
    required this.peakG,
  });
}

class TripScore {
  final int finalScore;
  final int brakingCount;
  final int accelerationCount;
  final int turnCount;
  final int speedingSeconds;
  final double tripDistanceKm;
  final int activeDrivingMinutes;
  final String contextLabel;
  final WeatherCondition weather;
  final String feedback;
  final Map<String, Object?> debugTrace;
  const TripScore({
    required this.finalScore,
    required this.brakingCount,
    required this.accelerationCount,
    required this.turnCount,
    required this.speedingSeconds,
    required this.tripDistanceKm,
    required this.activeDrivingMinutes,
    required this.contextLabel,
    required this.weather,
    required this.feedback,
    required this.debugTrace,
  });
}

class ScoringPipeline {
  final SpeedLimitProvider speedLimitProvider;
  final WeatherProvider weatherProvider;
  final ScoringConfig config;
  final DateTime Function() clock;

  // Event-detection thresholds. Pipeline-local (not on [ScoringConfig]) so
  // tests can tune them without perturbing the rest of the scoring math.
  // Defaults mirror [trip_engine.dart]._analyzeMotion.
  final double hardBrakeForwardAccel;
  final double hardAccelerationForwardAccel;
  final double sharpTurnGyroZAbs;
  final double sharpTurnMinSpeedKmh;
  final double sharpTurnSideAccelAbs;
  final int perEventBaseDeduction;

  // Weather risk multipliers. Combined multiplicatively with the
  // time-of-day multiplier from [contextForHour]. Exposed as a public
  // static so tests (and future production callers) can reference the
  // same defaults that govern scoring — moving the rain multiplier in
  // one place and forgetting to update the other is the kind of silent
  // drift this harness exists to prevent.
  static const Map<WeatherCondition, double> defaultWeatherMultipliers = {
    WeatherCondition.clear: 1.0,
    WeatherCondition.fog: 1.15,
    WeatherCondition.rain: 1.15,
    WeatherCondition.snow: 1.3,
    WeatherCondition.thunderstorm: 1.3,
  };

  final Map<WeatherCondition, double> weatherMultipliers;

  // Ultimate fallback when both the provider AND [GpsSample.roadClass]
  // lookup return null. 40 km/h is MoRTH's residential default.
  final int fallbackSpeedLimitKmh;

  ScoringPipeline({
    required this.speedLimitProvider,
    required this.weatherProvider,
    this.config = defaultScoringConfig,
    DateTime Function()? clock,
    this.hardBrakeForwardAccel = 15.0,
    this.hardAccelerationForwardAccel = -15.0,
    this.sharpTurnGyroZAbs = 1.5,
    this.sharpTurnMinSpeedKmh = 15.0,
    this.sharpTurnSideAccelAbs = 8.0,
    this.perEventBaseDeduction = 2,
    this.weatherMultipliers = defaultWeatherMultipliers,
    this.fallbackSpeedLimitKmh = 40,
  }) : clock = clock ?? DateTime.now;

  Future<TripScore> scoreTrip(TripInput input) async {
    final ctx = contextForHour(input.tripStartTime.hour, config);

    final weather = input.gpsSamples.isEmpty
        ? WeatherCondition.clear
        : await weatherProvider.getAt(
            input.gpsSamples.first.lat,
            input.gpsSamples.first.lng,
          );
    final weatherMult = weatherMultipliers[weather] ?? 1.0;
    final effectiveMultiplier = ctx.multiplier * weatherMult;

    final events = _detectEvents(input);
    final brakingCount = events.where((e) => e.type == 'braking').length;
    final accelerationCount =
        events.where((e) => e.type == 'acceleration').length;
    final turnCount = events.where((e) => e.type == 'turn').length;

    final speeding = await _computeSpeeding(input, effectiveMultiplier);

    // Per-event rounding (not total-then-round) mirrors trip_engine.dart:
    //   final int deduction = (2 * _contextMultiplier).round();
    //   score -= deduction;   // per event, not per sum
    final appliedPerEvent =
        (perEventBaseDeduction * effectiveMultiplier).round();
    final appliedEventDed = events.length * appliedPerEvent;
    final rawEventDed = events.length * perEventBaseDeduction;

    final finalScore =
        (100 - appliedEventDed - speeding.appliedDeduction).clamp(0, 100);

    final distanceKm = _estimateDistanceKm(input.gpsSamples);
    final activeMinutes = _activeDrivingMinutes(input.gpsSamples);

    final feedback = buildTripFeedback(
      brakingCount: brakingCount,
      accelerationCount: accelerationCount,
      turnCount: turnCount,
      speedingSeconds: speeding.totalSeconds,
      contextLabel: ctx.label,
      config: config,
    );

    return TripScore(
      finalScore: finalScore,
      brakingCount: brakingCount,
      accelerationCount: accelerationCount,
      turnCount: turnCount,
      speedingSeconds: speeding.totalSeconds,
      tripDistanceKm: distanceKm,
      activeDrivingMinutes: activeMinutes,
      contextLabel: ctx.label,
      weather: weather,
      feedback: feedback,
      debugTrace: {
        'contextMultiplier': ctx.multiplier,
        'weatherMultiplier': weatherMult,
        'effectiveMultiplier': effectiveMultiplier,
        'rawEventDeduction': rawEventDed,
        'rawSpeedDeduction': speeding.rawDeduction,
        'rawDeductionsTotal': rawEventDed + speeding.rawDeduction,
        'appliedPerEvent': appliedPerEvent,
        'appliedEventDeduction': appliedEventDed,
        'appliedSpeedDeduction': speeding.appliedDeduction,
        'appliedDeductionsTotal':
            appliedEventDed + speeding.appliedDeduction,
        'eventCount': events.length,
        'events': events
            .map((e) => {
                  'type': e.type,
                  'timestampMs': e.timestampMs,
                  'peakG': e.peakG,
                })
            .toList(),
      },
    );
  }

  /// Walks the accelerometer stream and emits one [DetectedEvent] per
  /// threshold crossing, debounced by a simple "previous sample was not
  /// an event" latch. Speed + yaw rate for turn detection come from the
  /// nearest GPS sample in time.
  List<DetectedEvent> _detectEvents(TripInput input) {
    final events = <DetectedEvent>[];
    bool latched = false;
    for (final s in input.accelerometerSamples) {
      final gps = _nearestGps(s.timestampMs, input.gpsSamples);
      final speedKmh = gps?.speedKmh ?? 0.0;
      final gyroZ = gps?.gyroZ ?? 0.0;

      String? type;
      double peakG = 0.0;
      if (s.y > hardBrakeForwardAccel) {
        type = 'braking';
        peakG = s.y;
      } else if (s.y < hardAccelerationForwardAccel) {
        type = 'acceleration';
        peakG = s.y;
      } else if (gyroZ.abs() > sharpTurnGyroZAbs &&
          speedKmh > sharpTurnMinSpeedKmh &&
          s.x.abs() > sharpTurnSideAccelAbs) {
        type = 'turn';
        peakG = s.x;
      }

      if (type != null && !latched) {
        events.add(DetectedEvent(
          type: type,
          timestampMs: s.timestampMs,
          peakG: peakG,
        ));
        latched = true;
      } else if (type == null) {
        latched = false;
      }
    }
    return events;
  }

  Future<_SpeedingStats> _computeSpeeding(
    TripInput input,
    double effectiveMultiplier,
  ) async {
    if (input.gpsSamples.length < 2) {
      return const _SpeedingStats(
        totalSeconds: 0,
        rawDeduction: 0,
        appliedDeduction: 0,
      );
    }
    int totalSec = 0;
    int continuousSec = 0;
    int rawDed = 0;
    int appliedDed = 0;

    // Each [GpsSample] represents the interval starting at its timestamp
    // and ending at the next sample's timestamp, at that sample's speed.
    // We walk the interval second-by-second so the every-5s speeding tick
    // fires identically to trip_engine.dart._tickSpeeding.
    for (var i = 0; i < input.gpsSamples.length - 1; i++) {
      final curr = input.gpsSamples[i];
      final next = input.gpsSamples[i + 1];
      final dtSec =
          ((next.timestampMs - curr.timestampMs) / 1000).round();
      if (dtSec <= 0) continue;

      final limit = await _resolveSpeedLimit(curr);
      final over = curr.speedKmh - limit;
      if (over <= 0) {
        continuousSec = 0;
        continue;
      }
      for (var t = 0; t < dtSec; t++) {
        continuousSec++;
        totalSec++;
        if (continuousSec % config.speedingSecondsPerEvent == 0) {
          final base = speedingBaseDeduction(over.toDouble(), config);
          rawDed += base;
          appliedDed += (base * effectiveMultiplier).round();
        }
      }
    }
    // Per-trip cap on speeding deduction: keeps a single sustained
    // tier-1 stretch from clamping the score to 0 and drowning out
    // every other signal in the trip. Applied to the multiplier-aware
    // deduction so the cap represents real points the driver lost,
    // not raw base points.
    final cappedApplied = appliedDed > config.maxSpeedingDeductionPerTrip
        ? config.maxSpeedingDeductionPerTrip
        : appliedDed;
    return _SpeedingStats(
      totalSeconds: totalSec,
      rawDeduction: rawDed,
      appliedDeduction: cappedApplied,
    );
  }

  Future<int> _resolveSpeedLimit(GpsSample sample) async {
    final fromProvider =
        await speedLimitProvider.getSpeedLimitKmh(sample.lat, sample.lng);
    if (fromProvider != null) return fromProvider;
    final fromRoadClass = sample.roadClass == null
        ? null
        : config.roadClassSpeedDefaultsKmh[sample.roadClass];
    return fromRoadClass ?? fallbackSpeedLimitKmh;
  }

  GpsSample? _nearestGps(int tMs, List<GpsSample> samples) {
    if (samples.isEmpty) return null;
    GpsSample best = samples.first;
    int bestDt = (best.timestampMs - tMs).abs();
    for (final s in samples) {
      final dt = (s.timestampMs - tMs).abs();
      if (dt < bestDt) {
        bestDt = dt;
        best = s;
      }
    }
    return best;
  }

  double _estimateDistanceKm(List<GpsSample> samples) {
    if (samples.length < 2) return 0.0;
    double km = 0.0;
    for (var i = 1; i < samples.length; i++) {
      final dt =
          (samples[i].timestampMs - samples[i - 1].timestampMs) / 1000.0;
      km += samples[i - 1].speedKmh * (dt / 3600.0);
    }
    return km;
  }

  int _activeDrivingMinutes(List<GpsSample> samples) {
    if (samples.length < 2) return 0;
    final startMs = samples.first.timestampMs;
    final endMs = samples.last.timestampMs;
    return ((endMs - startMs) / 60000).round();
  }
}

class _SpeedingStats {
  final int totalSeconds;
  final int rawDeduction;
  final int appliedDeduction;
  const _SpeedingStats({
    required this.totalSeconds,
    required this.rawDeduction,
    required this.appliedDeduction,
  });
}
