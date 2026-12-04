// Per-driver analytics over local trip history. Pure Dart, no Flutter,
// no I/O — every function takes typed input and returns a computed
// value. Designed to be portable: the same functions run on-device for
// the Driver Profile screen today and will lift into a backend fleet
// dashboard later without modification.
//
// Data source: the `trips` table written by TripEngine.stop() (schema
// in lib/core/db.dart). Per-trip GPS log + raw events live in CSVs
// referenced by `beta_sessions` — those aren't loaded here; hotspot
// detection that needs lat/lng samples is a future extension that will
// take a separate CSV-loading layer as input.
//
// Function categorisation:
//   - Tier 1: descriptive statistics + trend slope (deterministic,
//     well-understood, no model)
//   - Tier 2: event-rate trends, time-of-day patterns, anomaly z-scores
//     (still stat-driven; no ML yet)
//   - Tier 3: cohort clustering, predictive risk — deferred per
//     intelligence_layer_plan memory until backend lands.

import 'dart:math';

/// Compact per-trip summary read from the `trips` table. Wraps the
/// existing schema columns in a typed surface so the analytics
/// functions don't pass raw `Map<String, dynamic>` everywhere.
class TripSummary {
  final DateTime date;
  final int score;
  final int seconds;
  final double distanceKm;
  final double maxSpeed;
  final int harshBraking;
  final int harshAccel;
  final int sharpTurns;
  final int speedingCount;
  final int crashCount;
  final int smoothnessScore;
  final int speedScore;
  final int contextScore;
  final int consistencyScore;
  final int tripHour;
  final String contextLabel;
  final int speedingSeconds;

  const TripSummary({
    required this.date,
    required this.score,
    required this.seconds,
    required this.distanceKm,
    required this.maxSpeed,
    required this.harshBraking,
    required this.harshAccel,
    required this.sharpTurns,
    required this.speedingCount,
    required this.crashCount,
    required this.smoothnessScore,
    required this.speedScore,
    required this.contextScore,
    required this.consistencyScore,
    required this.tripHour,
    required this.contextLabel,
    required this.speedingSeconds,
  });

  /// Construct from a `trips` table row (the shape returned by
  /// `DatabaseHelper.getTrips()`). Tolerant of missing fields — older
  /// trips predate the v4 schema columns.
  factory TripSummary.fromRow(Map<String, dynamic> row) {
    final dateStr = row['date'] as String? ?? DateTime.now().toIso8601String();
    return TripSummary(
      date: DateTime.tryParse(dateStr) ?? DateTime.now(),
      score: (row['score'] as int?) ?? 100,
      seconds: (row['seconds'] as int?) ?? 0,
      distanceKm: (row['distance_km'] as num?)?.toDouble() ?? 0.0,
      maxSpeed: (row['max_speed'] as num?)?.toDouble() ?? 0.0,
      harshBraking: (row['harsh_braking'] as int?) ?? 0,
      harshAccel: (row['harsh_accel'] as int?) ?? 0,
      sharpTurns: (row['sharp_turns'] as int?) ?? 0,
      speedingCount: (row['speeding_count'] as int?) ?? 0,
      crashCount: (row['crash_count'] as int?) ?? 0,
      smoothnessScore: (row['smoothness_score'] as int?) ?? 100,
      speedScore: (row['speed_score'] as int?) ?? 100,
      contextScore: (row['context_score'] as int?) ?? 100,
      consistencyScore: (row['consistency_score'] as int?) ?? 100,
      tripHour: (row['trip_hour'] as int?) ?? 12,
      contextLabel: (row['contextlabelText'] as String?) ?? 'Normal',
      speedingSeconds: (row['speeding_seconds'] as int?) ?? 0,
    );
  }
}

// ─────────────────────────────────────────────────────────────────────────
// Tier 1: descriptive statistics
// ─────────────────────────────────────────────────────────────────────────

/// Aggregate descriptives across a list of trips. All fields zero / safe
/// when [trips] is empty.
class ScoreSummary {
  final int count;
  final double mean;
  final double median;
  final double stddev;
  final int min;
  final int max;
  final double totalDistanceKm;
  final int totalSeconds;
  const ScoreSummary({
    required this.count,
    required this.mean,
    required this.median,
    required this.stddev,
    required this.min,
    required this.max,
    required this.totalDistanceKm,
    required this.totalSeconds,
  });
  factory ScoreSummary.empty() => const ScoreSummary(
        count: 0,
        mean: 0,
        median: 0,
        stddev: 0,
        min: 0,
        max: 0,
        totalDistanceKm: 0,
        totalSeconds: 0,
      );
}

/// Count of consecutive "safe" trips ending at the most recent one.
/// A trip counts as safe when its score is >= [threshold] (default
/// 80). Walks from the newest trip backwards and stops at the first
/// sub-threshold trip. [trips] MUST be newest-first (the order
/// `DatabaseHelper.getTrips()` returns). Returns 0 when the most
/// recent trip itself isn't safe, so the UI only celebrates a live
/// streak.
///
/// Pure + cheap — recomputed on every home-screen load from the
/// already-fetched trip list, no extra query.
int computeSafeStreak(List<TripSummary> tripsNewestFirst,
    {int threshold = 80}) {
  var streak = 0;
  for (final t in tripsNewestFirst) {
    if (t.score >= threshold) {
      streak++;
    } else {
      break;
    }
  }
  return streak;
}

ScoreSummary computeScoreSummary(List<TripSummary> trips) {
  if (trips.isEmpty) return ScoreSummary.empty();
  final scores = trips.map((t) => t.score).toList()..sort();
  final n = scores.length;
  final mean = scores.reduce((a, b) => a + b) / n;
  // Median: middle for odd count, average of two middles for even.
  final median = n.isOdd
      ? scores[n ~/ 2].toDouble()
      : (scores[n ~/ 2 - 1] + scores[n ~/ 2]) / 2.0;
  // Sample stddev (n-1 divisor) — actuary convention. Reduces to 0
  // when only one sample is present.
  double stddev = 0.0;
  if (n > 1) {
    final variance =
        scores.map((s) => pow(s - mean, 2).toDouble()).reduce((a, b) => a + b) /
            (n - 1);
    stddev = sqrt(variance);
  }
  final totalDist = trips.fold<double>(0.0, (a, t) => a + t.distanceKm);
  final totalSec = trips.fold<int>(0, (a, t) => a + t.seconds);
  return ScoreSummary(
    count: n,
    mean: mean,
    median: median,
    stddev: stddev,
    min: scores.first,
    max: scores.last,
    totalDistanceKm: totalDist,
    totalSeconds: totalSec,
  );
}

// ─────────────────────────────────────────────────────────────────────────
// Tier 1: trend slope
// ─────────────────────────────────────────────────────────────────────────

enum TrendDirection { improving, stable, degrading, insufficient }

/// Linear-regression slope over (trip index, score) pairs. Slope unit:
/// score-points per trip. Direction is derived from slope magnitude
/// against a small dead-band so that a trip-to-trip jitter of ±1 pt
/// doesn't get called a "trend".
class TrendResult {
  final double slopePerTrip;
  final TrendDirection direction;
  final int sampleCount;
  const TrendResult({
    required this.slopePerTrip,
    required this.direction,
    required this.sampleCount,
  });
}

TrendResult computeScoreTrend(List<TripSummary> trips, {int minSamples = 3}) {
  if (trips.length < minSamples) {
    return TrendResult(
        slopePerTrip: 0, direction: TrendDirection.insufficient, sampleCount: trips.length);
  }
  // Sort chronologically (oldest first) so positive slope = improving.
  final sorted = [...trips]..sort((a, b) => a.date.compareTo(b.date));
  final n = sorted.length;
  double sumX = 0, sumY = 0, sumXY = 0, sumX2 = 0;
  for (int i = 0; i < n; i++) {
    final x = i.toDouble();
    final y = sorted[i].score.toDouble();
    sumX += x;
    sumY += y;
    sumXY += x * y;
    sumX2 += x * x;
  }
  final denom = n * sumX2 - sumX * sumX;
  // Defensive: denom == 0 only when all x are equal, impossible here.
  final slope = denom == 0 ? 0.0 : (n * sumXY - sumX * sumY) / denom;
  // Dead band: ≤0.5 pt/trip is jitter, > 0.5 is a real trend. Picked
  // so that 10 trips of true drift (e.g. consistently dropping 1 pt)
  // register but trip-to-trip noise doesn't.
  final TrendDirection dir = slope.abs() <= 0.5
      ? TrendDirection.stable
      : (slope > 0 ? TrendDirection.improving : TrendDirection.degrading);
  return TrendResult(slopePerTrip: slope, direction: dir, sampleCount: n);
}

// ─────────────────────────────────────────────────────────────────────────
// Tier 2: event-rate trends (harsh events per km)
// ─────────────────────────────────────────────────────────────────────────

/// Per-type harsh-event rates over the supplied trips. Rates are
/// events-per-100-km so single-decimal display is meaningful (e.g.
/// "2.3 brakes per 100km"). 100 km chosen because a typical Indian
/// trip is 15-30 km — per-km rates would be misleadingly tiny.
class EventRateSummary {
  final double brakesPer100Km;
  final double accelsPer100Km;
  final double turnsPer100Km;
  final double crashesPer100Km;
  const EventRateSummary({
    required this.brakesPer100Km,
    required this.accelsPer100Km,
    required this.turnsPer100Km,
    required this.crashesPer100Km,
  });
  factory EventRateSummary.zero() => const EventRateSummary(
      brakesPer100Km: 0, accelsPer100Km: 0, turnsPer100Km: 0, crashesPer100Km: 0);
}

EventRateSummary computeEventRates(List<TripSummary> trips) {
  if (trips.isEmpty) return EventRateSummary.zero();
  final totalDist =
      trips.fold<double>(0.0, (a, t) => a + t.distanceKm);
  if (totalDist < 0.5) return EventRateSummary.zero();
  int brakes = 0, accels = 0, turns = 0, crashes = 0;
  for (final t in trips) {
    brakes += t.harshBraking;
    accels += t.harshAccel;
    turns += t.sharpTurns;
    crashes += t.crashCount;
  }
  return EventRateSummary(
    brakesPer100Km: 100.0 * brakes / totalDist,
    accelsPer100Km: 100.0 * accels / totalDist,
    turnsPer100Km: 100.0 * turns / totalDist,
    crashesPer100Km: 100.0 * crashes / totalDist,
  );
}

// ─────────────────────────────────────────────────────────────────────────
// Tier 2: time-of-day pattern
// ─────────────────────────────────────────────────────────────────────────

/// Best / worst average-score hours from the trip history. Buckets
/// trips by trip_hour (which TripEngine writes as the trip-start
/// hour). Returns null for [bestHour] / [worstHour] when no two hours
/// have ≥2 trips each (insufficient data to call a "pattern").
class TimeOfDayPattern {
  final int? bestHour;
  final double bestHourAvgScore;
  final int? worstHour;
  final double worstHourAvgScore;
  final int sampleHours; // number of distinct hours represented
  const TimeOfDayPattern({
    required this.bestHour,
    required this.bestHourAvgScore,
    required this.worstHour,
    required this.worstHourAvgScore,
    required this.sampleHours,
  });
}

TimeOfDayPattern computeTimeOfDayPattern(List<TripSummary> trips) {
  final byHour = <int, List<int>>{};
  for (final t in trips) {
    byHour.putIfAbsent(t.tripHour, () => []).add(t.score);
  }
  // Require at least 2 trips in any hour-bucket to consider it
  // statistically meaningful. A single trip's score isn't a "pattern".
  final qualified = <int, double>{};
  byHour.forEach((hour, scores) {
    if (scores.length >= 2) {
      qualified[hour] = scores.reduce((a, b) => a + b) / scores.length;
    }
  });
  if (qualified.length < 2) {
    return TimeOfDayPattern(
      bestHour: null,
      bestHourAvgScore: 0,
      worstHour: null,
      worstHourAvgScore: 0,
      sampleHours: qualified.length,
    );
  }
  int bestH = qualified.keys.first;
  int worstH = qualified.keys.first;
  qualified.forEach((h, avg) {
    if (avg > qualified[bestH]!) bestH = h;
    if (avg < qualified[worstH]!) worstH = h;
  });
  return TimeOfDayPattern(
    bestHour: bestH,
    bestHourAvgScore: qualified[bestH]!,
    worstHour: worstH,
    worstHourAvgScore: qualified[worstH]!,
    sampleHours: qualified.length,
  );
}

// ─────────────────────────────────────────────────────────────────────────
// Tier 2: anomaly detection (z-score against history)
// ─────────────────────────────────────────────────────────────────────────

enum AnomalySeverity { none, mild, strong }

/// Anomaly classification for [currentTrip] against the distribution of
/// [history]. Severity bands:
///   - |z| < 1.5  → none
///   - 1.5 ≤ |z| < 2.5 → mild
///   - |z| ≥ 2.5  → strong
/// `direction` is sign of z: positive = better than usual (high score),
/// negative = worse than usual.
class AnomalyResult {
  final double zScore;
  final AnomalySeverity severity;
  final bool aboveBaseline;
  const AnomalyResult({
    required this.zScore,
    required this.severity,
    required this.aboveBaseline,
  });
  factory AnomalyResult.insufficient() => const AnomalyResult(
      zScore: 0, severity: AnomalySeverity.none, aboveBaseline: false);
}

AnomalyResult detectScoreAnomaly(List<TripSummary> history, TripSummary currentTrip) {
  if (history.length < 3) return AnomalyResult.insufficient();
  final summary = computeScoreSummary(history);
  if (summary.stddev < 0.01) return AnomalyResult.insufficient();
  final z = (currentTrip.score - summary.mean) / summary.stddev;
  final absZ = z.abs();
  final sev = absZ < 1.5
      ? AnomalySeverity.none
      : (absZ < 2.5 ? AnomalySeverity.mild : AnomalySeverity.strong);
  return AnomalyResult(zScore: z, severity: sev, aboveBaseline: z > 0);
}

// ─────────────────────────────────────────────────────────────────────────
// Narrative insights
// ─────────────────────────────────────────────────────────────────────────

/// Single human-readable insight derived from one of the analytics
/// functions above. Ordered by [priority] when assembling a list — the
/// UI shows top N. Priority bands:
///   - 100+  alerts (strong anomalies, crashes)
///   - 50-99 noteworthy trends
///   - 0-49  ambient observations ("nothing alarming this week")
class CoachingInsight {
  final String headline;
  final String? detail;
  final int priority;
  const CoachingInsight({
    required this.headline,
    this.detail,
    required this.priority,
  });
}

/// Builds a prioritised list of insights for the driver-profile UI from
/// the analytics primitives above. UI typically renders the top 3-5.
/// Returns an empty list if there isn't enough data for any.
///
/// [hindi] controls the language of the generated headline/detail
/// strings. trends.dart stays pure-Dart with no Flutter dependency;
/// the caller (typically AccountScreen) passes
/// `localeNotifier.isHindi`. Default is English.
List<CoachingInsight> summarizeForDriver(
  List<TripSummary> history, {
  bool hindi = false,
}) {
  final out = <CoachingInsight>[];
  if (history.isEmpty) return out;

  final summary = computeScoreSummary(history);
  final trend = computeScoreTrend(history);
  final rates = computeEventRates(history);
  final timeOfDay = computeTimeOfDayPattern(history);

  // Trend-direction insights (medium-priority)
  if (trend.direction == TrendDirection.improving) {
    out.add(CoachingInsight(
      headline: hindi ? 'आपकी ड्राइविंग सुधर रही है' : 'Your driving is improving',
      detail: hindi
          ? 'पिछली ${trend.sampleCount} यात्राओं में स्कोर औसतन ${trend.slopePerTrip.toStringAsFixed(1)} अंक प्रति यात्रा बढ़ रहा है।'
          : 'Average score is trending up by ${trend.slopePerTrip.toStringAsFixed(1)} pts per trip across the last ${trend.sampleCount} trips.',
      priority: 70,
    ));
  } else if (trend.direction == TrendDirection.degrading) {
    out.add(CoachingInsight(
      headline: hindi ? 'आपके स्कोर गिर रहे हैं' : 'Your scores are slipping',
      detail: hindi
          ? 'स्कोर ${trend.slopePerTrip.abs().toStringAsFixed(1)} अंक प्रति यात्रा घट रहा है — हालिया हार्ष-इवेंट पैटर्न देखें।'
          : 'Average score is trending down by ${trend.slopePerTrip.abs().toStringAsFixed(1)} pts per trip — worth a look at recent harsh-event patterns.',
      priority: 80,
    ));
  } else if (trend.direction == TrendDirection.stable) {
    out.add(CoachingInsight(
      headline: hindi ? 'स्थिर ड्राइविंग' : 'Consistent driving',
      detail: hindi
          ? 'पिछली ${trend.sampleCount} यात्राओं में आपके स्कोर स्थिर हैं (औसत ${summary.mean.round()})।'
          : 'Your scores have been steady over the last ${trend.sampleCount} trips (avg ${summary.mean.round()}).',
      priority: 30,
    ));
  }

  // Recent anomaly (highest priority when present)
  if (history.length >= 4) {
    final mostRecent = history.reduce((a, b) => a.date.isAfter(b.date) ? a : b);
    final priorTrips = history.where((t) => t.date != mostRecent.date).toList();
    final anomaly = detectScoreAnomaly(priorTrips, mostRecent);
    if (anomaly.severity == AnomalySeverity.strong) {
      out.add(CoachingInsight(
        headline: anomaly.aboveBaseline
            ? (hindi ? 'काफ़ी समय बाद आपकी सबसे अच्छी यात्रा' : 'Your best trip in a while')
            : (hindi ? 'एक काफ़ी मुश्किल यात्रा' : 'A noticeably rough trip'),
        detail: hindi
            ? 'इस यात्रा का स्कोर ${mostRecent.score} है, आपका औसत ${summary.mean.round()} है (z = ${anomaly.zScore.toStringAsFixed(1)})।'
            : 'This trip scored ${mostRecent.score} vs your ${summary.mean.round()} average (z = ${anomaly.zScore.toStringAsFixed(1)}).',
        priority: anomaly.aboveBaseline ? 60 : 110,
      ));
    } else if (anomaly.severity == AnomalySeverity.mild) {
      out.add(CoachingInsight(
        headline: anomaly.aboveBaseline
            ? (hindi ? 'आपकी सामान्य यात्रा से बेहतर' : 'Better than your typical trip')
            : (hindi ? 'आपके औसत से थोड़ा कम' : 'Slightly below your average'),
        detail: hindi
            ? 'स्कोर ${mostRecent.score}, औसत ${summary.mean.round()}।'
            : 'Score ${mostRecent.score} vs average ${summary.mean.round()}.',
        priority: 45,
      ));
    }
  }

  // Time-of-day pattern (low-medium priority when present)
  if (timeOfDay.bestHour != null && timeOfDay.worstHour != null) {
    final gap = timeOfDay.bestHourAvgScore - timeOfDay.worstHourAvgScore;
    if (gap >= 8) {
      out.add(CoachingInsight(
        headline: hindi
            ? 'कुछ समय में आप बेहतर चलाते हैं'
            : 'You drive better at certain times',
        detail: hindi
            ? '${_fmtHour(timeOfDay.bestHour!)} पर शुरू की यात्राओं का औसत ${timeOfDay.bestHourAvgScore.round()}; '
                '${_fmtHour(timeOfDay.worstHour!)} पर औसत ${timeOfDay.worstHourAvgScore.round()}।'
            : 'Trips starting at ${_fmtHour(timeOfDay.bestHour!)} average ${timeOfDay.bestHourAvgScore.round()}; '
                '${_fmtHour(timeOfDay.worstHour!)} trips average ${timeOfDay.worstHourAvgScore.round()}.',
        priority: 40,
      ));
    }
  }

  // Event-rate observations (ambient)
  if (rates.brakesPer100Km > 5) {
    out.add(CoachingInsight(
      headline: hindi
          ? 'तेज़ ब्रेक आपकी सबसे आम घटना है'
          : 'Hard braking is your most common event',
      detail: hindi
          ? 'प्रति 100 किमी ${rates.brakesPer100Km.toStringAsFixed(1)} तेज़ ब्रेक — रुकने का पहले से अंदाज़ा लगाने की कोशिश करें।'
          : '${rates.brakesPer100Km.toStringAsFixed(1)} hard brakes per 100 km — look for opportunities to anticipate stops earlier.',
      priority: 55,
    ));
  }
  if (rates.crashesPer100Km > 0) {
    out.add(CoachingInsight(
      headline: hindi
          ? 'क्रैश-स्तर की घटना दर्ज हुई'
          : 'Crash-level event recorded',
      detail: hindi
          ? 'प्रति 100 किमी ${(rates.crashesPer100Km).toStringAsFixed(2)} क्रैश घटनाएँ। हर एक गंभीर है — संबंधित यात्राओं की समीक्षा करें।'
          : '${(rates.crashesPer100Km).toStringAsFixed(2)} crash events per 100 km. Each one is a serious incident — review the affected trips.',
      priority: 120,
    ));
  }

  // Sort by priority (high first) for the UI
  out.sort((a, b) => b.priority.compareTo(a.priority));
  return out;
}

/// Hour-of-day formatter — 13 → "1pm", 0 → "12am", etc.
String _fmtHour(int h) {
  final norm = ((h % 24) + 24) % 24;
  if (norm == 0) return '12am';
  if (norm < 12) return '${norm}am';
  if (norm == 12) return '12pm';
  return '${norm - 12}pm';
}
