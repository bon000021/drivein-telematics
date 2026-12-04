// Pure scoring helpers for the trip flow. No Flutter, no widget state, no
// I/O — every function here takes primitives and returns a value, so it can
// be unit-tested without sensor or UI plumbing.

import 'dart:math';

/// All tunable constants for the scoring pipeline. Every function in this
/// file accepts an optional [ScoringConfig]; callers that don't care can
/// rely on [defaultScoringConfig].
class ScoringConfig {
  // Time-of-day risk multipliers.
  final double nightMultiplier;
  final double rushHourMultiplier;
  final double normalMultiplier;

  // Speeding tier cutoffs (km/h over the limit) and per-tier base deductions.
  final double speedingTier1Cutoff;
  final double speedingTier2Cutoff;
  final int speedingTier1Deduction;
  final int speedingTier2Deduction;
  final int speedingTier3Deduction;

  // Consistency sub-score bands (stddev thresholds) and their scores.
  final double consistencyLowStddev;
  final double consistencyMidStddev;
  final int consistencyTopScore;
  final int consistencyMidScore;
  final int consistencyLowScore;

  // Minimum history samples before consistency is scored.
  final int consistencyMinSamples;

  // Ratio used to convert sustained speeding seconds into an "event-equivalent"
  // weight when ranking trip issues (and the cadence at which the trip engine
  // applies a speeding deduction tick).
  final int speedingSecondsPerEvent;

  /// **Deprecated** as of 2026-05-21. Kept for backwards-compat with the
  /// `lib/scoring/scoring_pipeline.dart` parallel harness, which still
  /// uses a flat cap. TripEngine's live scoring uses the soft-cap curve
  /// defined by [speedingSoftCapTier1] / [speedingSoftCapTier2] /
  /// [speedingHardCap] — see [applySpeedingSoftCap].
  final int maxSpeedingDeductionPerTrip;

  /// Soft-cap tier breakpoints (raw, pre-cap speeding deduction points).
  /// The cap shape is piecewise linear: full credit below [tier1Limit],
  /// half-rate between tier1 and tier2, quarter-rate above tier2, hard
  /// ceiling at [speedingHardCap]. Replaces the flat 30-pt cap so that
  /// "lightly speeding" (~5-15 min over limit) and "heavily speeding"
  /// (~30+ min sustained) produce visibly different scores instead of
  /// both clamping to -30.
  ///
  /// Defaults chosen so the upper-end effective deduction roughly
  /// matches the old flat cap (raw ~50-60 produces ~30-35 effective)
  /// while preserving differentiation in the 20-50 raw range.
  final int speedingSoftCapTier1;
  final int speedingSoftCapTier2;
  final int speedingHardCap;

  /// Fallback speed limits (km/h) by OSM `highway=` tag value, applied
  /// only when a way has no parseable `maxspeed` tag. Indian MoRTH
  /// defaults. These are *assumptions*, not posted limits — every
  /// fallback use should be logged so we can audit how much of our
  /// scoring comes from real data vs. defaults.
  final Map<String, int> roadClassSpeedDefaultsKmh;

  // ── Vehicle-class tunables (added 2026-05-26) ─────────────────────────
  // Per-vehicle-class profiles use these to differentiate scoring for
  // cars vs auto-rickshaws vs school vans vs buses.

  /// Scales the harsh-event tier thresholds inside TripEngine's
  /// `_brakeSeverity` / `_accelSeverity` / `_turnSeverity`. Default
  /// 1.0 = the historical thresholds (calibrated against car beta
  /// data). 0.7 (bus) means a 7.7 m/s² brake reads as tier-1 instead
  /// of 11 m/s². Larger or smaller vehicles produce less or more
  /// g-force for the same driving style — the multiplier compensates.
  final double harshEventSensitivity;

  /// Fallback speed limit (km/h) for urban / city-class roads when
  /// OSM has no maxspeed tag and the road isn't recognised as
  /// highway-class. Was a TripEngine private constant; now per-class
  /// so a bus's "city default" can be lower than a car's.
  final int speedLimitFallbackKmh;

  /// Fallback speed limit (km/h) once adaptive highway detection
  /// flips on. Was a TripEngine private constant; now per-class so
  /// a bus on a highway uses 80 vs a car's 120.
  final int highwayFallbackKmh;

  /// Tolerance buffer (km/h) added to OSM / fallback limits before
  /// counting a sample as speeding. Absorbs OSM's well-known
  /// conservative-tagging bias for Indian roads. Was a TripEngine
  /// private constant; now per-class — buses get less leeway than
  /// cars because the consequences of a bus running 20 over the
  /// limit are worse.
  final int speedLimitToleranceKmh;

  /// Minimum speed (km/h) for harsh brake/accel detection to fire.
  /// Below this, the kinetic energy is too low for a physically
  /// real harsh event — anything detected is sensor noise or phone
  /// handling. Was a TripEngine private constant; now per-class
  /// since buses' "slow" is faster than cars' "slow" in absolute
  /// terms (a bus at 5 km/h still has a lot of mass).
  final double minBrakeAccelSpeedKmh;

  const ScoringConfig({
    this.nightMultiplier = 1.5,
    this.rushHourMultiplier = 1.2,
    this.normalMultiplier = 1.0,
    this.speedingTier1Cutoff = 10,
    this.speedingTier2Cutoff = 25,
    this.speedingTier1Deduction = 1,
    this.speedingTier2Deduction = 2,
    this.speedingTier3Deduction = 4,
    this.consistencyLowStddev = 5,
    this.consistencyMidStddev = 15,
    this.consistencyTopScore = 100,
    this.consistencyMidScore = 85,
    this.consistencyLowScore = 60,
    this.consistencyMinSamples = 3,
    this.speedingSecondsPerEvent = 5,
    this.maxSpeedingDeductionPerTrip = 30,
    this.speedingSoftCapTier1 = 20,
    this.speedingSoftCapTier2 = 35,
    // 2026-05-25: temporarily lowered from 55 to 15 while we gather
    // real-world data on "what does average urban speeding look like"
    // across our beta users' actual routes. OSM tends to mark every
    // road conservatively (40 km/h on roads where 55 is the de-facto
    // norm), so the +20 tolerance buffer + this gentle ceiling absorb
    // OSM's strictness until we can swap in a flow-data overlay
    // (Phase 2). Easy to revert: this single constant.
    this.speedingHardCap = 15,
    this.roadClassSpeedDefaultsKmh = const {
      'motorway': 100,
      'motorway_link': 100,
      'trunk': 100,
      'trunk_link': 100,
      'primary': 80,
      'primary_link': 80,
      'secondary': 60,
      'secondary_link': 60,
      'tertiary': 60,
      'tertiary_link': 60,
      'residential': 40,
      'unclassified': 40,
      'service': 30,
      'living_street': 30,
    },
    // Per-class defaults match the historical TripEngine private
    // constants — keeps the default profile (car) bit-identical to
    // pre-2026-05-26 scoring.
    this.harshEventSensitivity = 1.0,
    this.speedLimitFallbackKmh = 80,
    this.highwayFallbackKmh = 120,
    this.speedLimitToleranceKmh = 20,
    this.minBrakeAccelSpeedKmh = 10.0,
  });
}

const ScoringConfig defaultScoringConfig = ScoringConfig();

// ── Per-vehicle-class scoring profiles ────────────────────────────────────
// Numbers are starting points — calibrate against real fleet data as
// each class joins beta. Each profile only diverges from the default
// (car) for the fields where the vehicle type actually matters.

/// Car / sedan. Default profile; matches the historical TripEngine
/// constants bit-for-bit so existing beta data stays comparable.
const ScoringConfig carScoringConfig = ScoringConfig();

/// Auto-rickshaw. Smaller vehicle, lower top speed, tighter
/// highway-fallback default. Slight harsh-event sensitivity bump
/// because the suspension transmits more g-force per real braking
/// action than a sedan.
const ScoringConfig autoRickshawScoringConfig = ScoringConfig(
  harshEventSensitivity: 0.85,
  highwayFallbackKmh: 70,
  speedLimitToleranceKmh: 15,
);

/// School van. Mid-size, kids onboard → tightest tolerances.
/// Lower harsh-event sensitivity than car because gentle braking
/// matters more than for solo drivers; lower speed-limit tolerance
/// for the same reason.
const ScoringConfig schoolVanScoringConfig = ScoringConfig(
  harshEventSensitivity: 0.80,
  highwayFallbackKmh: 80,
  speedLimitToleranceKmh: 10,
);

/// Bus. Largest vehicle in the fleet typology. Significantly lower
/// harsh-event sensitivity because a bus produces less g-force per
/// "harsh" driver action than smaller vehicles. Highway-fallback at
/// 80 (typical Indian commercial-vehicle highway limit).
const ScoringConfig busScoringConfig = ScoringConfig(
  harshEventSensitivity: 0.70,
  highwayFallbackKmh: 80,
  speedLimitToleranceKmh: 15,
  minBrakeAccelSpeedKmh: 5.0,
);

/// Lookup helper for the `vehicle_class` string from prefs /
/// drivers.vehicle_class. Falls back to [carScoringConfig] for any
/// unknown value so a misspelled class doesn't break scoring.
ScoringConfig scoringConfigForVehicleClass(String? cls) {
  switch (cls) {
    case 'auto_rickshaw':
      return autoRickshawScoringConfig;
    case 'school_van':
      return schoolVanScoringConfig;
    case 'bus':
      return busScoringConfig;
    case 'car':
    default:
      return carScoringConfig;
  }
}

/// Time-of-day risk context. Mistakes at night or rush hour weigh more,
/// but a clean trip in those windows still scores 100.
({double multiplier, String label}) contextForHour(
  int hour, [
  ScoringConfig config = defaultScoringConfig,
]) {
  if (hour >= 22 || hour < 5) {
    return (multiplier: config.nightMultiplier, label: 'Night Drive');
  }
  if ((hour >= 8 && hour < 10) || (hour >= 17 && hour < 20)) {
    return (multiplier: config.rushHourMultiplier, label: 'Rush Hour');
  }
  return (multiplier: config.normalMultiplier, label: 'Normal');
}

/// Per-tier *base* deduction for sustained speeding, given how many km/h
/// the driver is over the limit. The caller is still responsible for
/// applying the time-of-day context multiplier from [contextForHour].
/// Returns 0 if not over the limit.
int speedingBaseDeduction(
  double overKmh, [
  ScoringConfig config = defaultScoringConfig,
]) {
  if (overKmh <= 0) return 0;
  if (overKmh <= config.speedingTier1Cutoff) return config.speedingTier1Deduction;
  if (overKmh <= config.speedingTier2Cutoff) return config.speedingTier2Deduction;
  return config.speedingTier3Deduction;
}

/// Applies the soft-cap diminishing-returns curve to a raw speeding
/// deduction total. Replaces the legacy flat cap
/// ([ScoringConfig.maxSpeedingDeductionPerTrip]) so that "5 min over
/// limit" and "30 min over limit" don't collapse to the same -30:
///
///   - 0..[tier1] points              → 100% (full credit)
///   - [tier1]..[tier2] points        → 50% rate
///   - above [tier2]                  → 25% rate
///   - hard ceiling at [hardCap]
///
/// With defaults (tier1=20, tier2=35, hardCap=55):
///   - raw  15 → 15  (linear)
///   - raw  20 → 20  (linear boundary)
///   - raw  30 → 25  (20 full + 10/2 = 5)
///   - raw  35 → 27  (20 full + 15/2 = 7.5 → 7 with int div)
///   - raw  50 → 30  (20 + 7 + 15/4 = 3)
///   - raw 100 → 43  (20 + 7 + 65/4 = 16)
///   - raw 500 → 55  (hard ceiling)
///
/// Caller still applies the per-trip context + weather multipliers
/// before this function — see TripEngine.stop() composition.
int applySpeedingSoftCap(
  int rawTotal, [
  ScoringConfig config = defaultScoringConfig,
]) {
  // Hard ceiling applied to ALL paths, not just tier 3 — otherwise
  // lowering [ScoringConfig.speedingHardCap] below [speedingSoftCapTier1]
  // would silently leak past the cap in the linear zone.
  final cap = config.speedingHardCap;
  if (rawTotal <= config.speedingSoftCapTier1) {
    return rawTotal > cap ? cap : rawTotal;
  }
  final tier1Over = rawTotal - config.speedingSoftCapTier1;
  if (rawTotal <= config.speedingSoftCapTier2) {
    final r = config.speedingSoftCapTier1 + tier1Over ~/ 2;
    return r > cap ? cap : r;
  }
  final tier2Portion =
      (config.speedingSoftCapTier2 - config.speedingSoftCapTier1) ~/ 2;
  final tier3Raw = rawTotal - config.speedingSoftCapTier2;
  final result =
      config.speedingSoftCapTier1 + tier2Portion + tier3Raw ~/ 4;
  return result > cap ? cap : result;
}

/// Consistency sub-score from recent trip scores (any order). Returns the
/// top score if there are fewer than [ScoringConfig.consistencyMinSamples]
/// samples — not enough data to penalise variance.
///
/// Uses *sample* standard deviation (Bessel's correction, divisor n-1)
/// rather than population stddev. This is what an actuary expects when
/// we pitch insurers: we're treating the recent history as a sample of
/// the driver's underlying behaviour, not the whole population of trips
/// they will ever take.
int consistencyScoreFromHistory(
  List<int> recentScores, [
  ScoringConfig config = defaultScoringConfig,
]) {
  if (recentScores.length < config.consistencyMinSamples) {
    return config.consistencyTopScore;
  }
  final mean = recentScores.reduce((a, b) => a + b) / recentScores.length;
  final variance = recentScores
          .map((s) => (s - mean) * (s - mean))
          .reduce((a, b) => a + b) /
      (recentScores.length - 1);
  final stddev = sqrt(variance);
  if (stddev <= config.consistencyLowStddev) return config.consistencyTopScore;
  if (stddev <= config.consistencyMidStddev) return config.consistencyMidScore;
  return config.consistencyLowScore;
}

/// One candidate "issue" for trip feedback. Weight drives sort order when
/// picking the dominant issue; message is the already-rendered sentence.
class _Issue {
  final String key;
  final num weight;
  final String message;
  const _Issue(this.key, this.weight, this.message);
}

/// Localised feedback strings. Keyed by locale code, then message key.
/// Templates use `{count}` and `{seconds}` placeholders. Missing keys in
/// a non-English locale fall back to English.
const Map<String, Map<String, String>> _feedbackStrings = {
  'en': {
    'clean_trip':
        'Clean trip. Smooth inputs, controlled speed, confident cornering — '
            'keep this up and your score trend will climb.',
    'braking_single':
        'You braked hard once — try reading traffic further ahead so you can '
            'ease off the accelerator instead of stabbing the brakes.',
    'braking_multi':
        'You braked hard {count} times — try reading traffic further ahead '
            'so you can ease off the accelerator instead of stabbing the brakes.',
    'accel_single':
        'Your acceleration was aggressive once — squeeze the throttle in '
            'progressively rather than jumping on it. Smoother launches also '
            'save fuel.',
    'accel_multi':
        'Your acceleration was aggressive {count} times — squeeze the '
            'throttle in progressively rather than jumping on it. Smoother '
            'launches also save fuel.',
    'turns_single':
        'You took a corner faster than ideal — slow down *before* the turn, '
            'not during it. Your passengers will feel the difference.',
    'turns_multi':
        'You took {count} corners faster than ideal — slow down *before* the '
            'turn, not during it. Your passengers will feel the difference.',
    'speed':
        'You spent {seconds}s above the speed limit. Highway cruising is fine, '
            'but keep it at or near the limit — that\'s where insurers draw '
            'the line on risk.',
    'night_suffix':
        'Night driving amplifies every mistake — visibility drops and '
            'reaction times are slower, so errors count for more.',
    'rush_suffix':
        'Rush-hour traffic adds pressure; leave more following distance and '
            'you\'ll need fewer hard corrections.',
  },
  'hi': {
    // TODO: Hindi translations. Keys must mirror the 'en' map above.
    // Missing keys fall through to English at render time.
  },
};

String _t(String locale, String key) {
  final localised = _feedbackStrings[locale]?[key];
  if (localised != null && localised.isNotEmpty) return localised;
  return _feedbackStrings['en']![key]!;
}

String _fmt(String template, Map<String, Object> vars) {
  var out = template;
  vars.forEach((k, v) => out = out.replaceAll('{$k}', '$v'));
  return out;
}

/// Single-paragraph trip feedback. Picks the dominant issue by impact —
/// speeding is weighted by time, events by count, so 30s over the limit
/// outweighs one stray hard brake. Adds a context nudge for risk-weighted
/// hours.
String buildTripFeedback({
  required int brakingCount,
  required int accelerationCount,
  required int turnCount,
  required int speedingSeconds,
  required String contextLabel,
  String locale = 'en',
  ScoringConfig config = defaultScoringConfig,
}) {
  final total = brakingCount +
      accelerationCount +
      turnCount +
      (speedingSeconds > 0 ? 1 : 0);
  if (total == 0) {
    return _t(locale, 'clean_trip');
  }

  final issues = <_Issue>[
    _Issue(
      'braking',
      brakingCount,
      _fmt(
        _t(locale, brakingCount == 1 ? 'braking_single' : 'braking_multi'),
        {'count': brakingCount},
      ),
    ),
    _Issue(
      'accel',
      accelerationCount,
      _fmt(
        _t(locale, accelerationCount == 1 ? 'accel_single' : 'accel_multi'),
        {'count': accelerationCount},
      ),
    ),
    _Issue(
      'turns',
      turnCount,
      _fmt(
        _t(locale, turnCount == 1 ? 'turns_single' : 'turns_multi'),
        {'count': turnCount},
      ),
    ),
    _Issue(
      'speed',
      speedingSeconds / config.speedingSecondsPerEvent,
      _fmt(_t(locale, 'speed'), {'seconds': speedingSeconds}),
    ),
  ]..sort((x, y) => y.weight.compareTo(x.weight));

  final primary = issues.first.message;

  if (contextLabel == 'Night Drive') {
    return '$primary  ${_t(locale, 'night_suffix')}';
  }
  if (contextLabel == 'Rush Hour') {
    return '$primary  ${_t(locale, 'rush_suffix')}';
  }
  return primary;
}
