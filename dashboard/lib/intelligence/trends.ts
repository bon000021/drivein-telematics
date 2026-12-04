// Per-driver analytics over trip history. Mirror of
// `lib/intelligence/trends.dart` from the phone app — same function
// names, same signatures, same numeric behaviour — so the same
// "brain" powers the driver's AccountScreen on the phone AND this
// dashboard's per-driver detail page. Keep them in sync; if you
// touch one, touch the other.
//
// English-only on the dashboard (no Hindi parameter — drivers see
// Hindi in the phone app, fleet managers see English here).
//
// Pure TS, no React, no Supabase. Takes typed inputs, returns
// computed values. The caller (queries/driver-detail.ts) maps
// Supabase rows into TripSummary and hands them in.

// ── Trip summary input shape ────────────────────────────────────

export interface TripSummary {
  date: Date;
  score: number;
  seconds: number;
  distanceKm: number;
  maxSpeed: number;
  // Counts come straight from the `counts` jsonb column.
  harshBraking: number;
  harshAccel: number;
  sharpTurns: number;
  speedingCount: number;
  crashCount: number;
  // Sub-scores from the `subscores` jsonb column.
  smoothnessScore: number;
  speedScore: number;
  contextScore: number;
  consistencyScore: number;
  tripHour: number;
  speedingSeconds: number;
}

// ── Tier 1: descriptive statistics ──────────────────────────────

export interface ScoreSummary {
  count: number;
  mean: number;
  median: number;
  stddev: number;
  min: number;
  max: number;
  totalDistanceKm: number;
  totalSeconds: number;
}

const EMPTY_SUMMARY: ScoreSummary = {
  count: 0, mean: 0, median: 0, stddev: 0, min: 0, max: 0,
  totalDistanceKm: 0, totalSeconds: 0,
};

export function computeScoreSummary(trips: TripSummary[]): ScoreSummary {
  if (trips.length === 0) return EMPTY_SUMMARY;
  const scores = trips.map((t) => t.score).sort((a, b) => a - b);
  const n = scores.length;
  const mean = scores.reduce((a, b) => a + b, 0) / n;
  // Median: middle value for odd, average of two middles for even.
  const median =
    n % 2 === 1
      ? scores[Math.floor(n / 2)]
      : (scores[n / 2 - 1] + scores[n / 2]) / 2;
  // Sample stddev (n-1 divisor). 0 when only one sample.
  let stddev = 0;
  if (n > 1) {
    const variance =
      scores.reduce((sum, s) => sum + (s - mean) ** 2, 0) / (n - 1);
    stddev = Math.sqrt(variance);
  }
  const totalDist = trips.reduce((a, t) => a + t.distanceKm, 0);
  const totalSec = trips.reduce((a, t) => a + t.seconds, 0);
  return {
    count: n,
    mean,
    median,
    stddev,
    min: scores[0],
    max: scores[scores.length - 1],
    totalDistanceKm: totalDist,
    totalSeconds: totalSec,
  };
}

// ── Tier 1: trend slope ─────────────────────────────────────────

export type TrendDirection = "improving" | "stable" | "degrading" | "insufficient";

export interface TrendResult {
  slopePerTrip: number;
  direction: TrendDirection;
  sampleCount: number;
}

/// Linear-regression slope over (trip index, score) pairs. Positive
/// slope = improving over time. Dead band of ±0.5 pt/trip so
/// trip-to-trip jitter doesn't read as a trend.
export function computeScoreTrend(
  trips: TripSummary[],
  opts: { minSamples?: number } = {},
): TrendResult {
  const minSamples = opts.minSamples ?? 3;
  if (trips.length < minSamples) {
    return { slopePerTrip: 0, direction: "insufficient", sampleCount: trips.length };
  }
  const sorted = [...trips].sort((a, b) => a.date.getTime() - b.date.getTime());
  const n = sorted.length;
  let sumX = 0, sumY = 0, sumXY = 0, sumX2 = 0;
  for (let i = 0; i < n; i++) {
    const x = i;
    const y = sorted[i].score;
    sumX += x;
    sumY += y;
    sumXY += x * y;
    sumX2 += x * x;
  }
  const denom = n * sumX2 - sumX * sumX;
  const slope = denom === 0 ? 0 : (n * sumXY - sumX * sumY) / denom;
  let direction: TrendDirection;
  if (Math.abs(slope) <= 0.5) direction = "stable";
  else if (slope > 0) direction = "improving";
  else direction = "degrading";
  return { slopePerTrip: slope, direction, sampleCount: n };
}

// ── Tier 2: event-rate trends ───────────────────────────────────

export interface EventRateSummary {
  brakesPer100Km: number;
  accelsPer100Km: number;
  turnsPer100Km: number;
  crashesPer100Km: number;
}

const ZERO_RATES: EventRateSummary = {
  brakesPer100Km: 0, accelsPer100Km: 0, turnsPer100Km: 0, crashesPer100Km: 0,
};

export function computeEventRates(trips: TripSummary[]): EventRateSummary {
  if (trips.length === 0) return ZERO_RATES;
  const totalDist = trips.reduce((a, t) => a + t.distanceKm, 0);
  // Guard against divide-by-tiny — sub-500m trips are noise from
  // never-moved phone, not real driving.
  if (totalDist < 0.5) return ZERO_RATES;
  let brakes = 0, accels = 0, turns = 0, crashes = 0;
  for (const t of trips) {
    brakes += t.harshBraking;
    accels += t.harshAccel;
    turns += t.sharpTurns;
    crashes += t.crashCount;
  }
  return {
    brakesPer100Km: (100 * brakes) / totalDist,
    accelsPer100Km: (100 * accels) / totalDist,
    turnsPer100Km: (100 * turns) / totalDist,
    crashesPer100Km: (100 * crashes) / totalDist,
  };
}

// ── Tier 2: time-of-day pattern ─────────────────────────────────

export interface TimeOfDayPattern {
  bestHour: number | null;
  bestHourAvgScore: number;
  worstHour: number | null;
  worstHourAvgScore: number;
  sampleHours: number;
}

export function computeTimeOfDayPattern(trips: TripSummary[]): TimeOfDayPattern {
  const byHour = new Map<number, number[]>();
  for (const t of trips) {
    if (!byHour.has(t.tripHour)) byHour.set(t.tripHour, []);
    byHour.get(t.tripHour)!.push(t.score);
  }
  // Require ≥2 trips in any hour bucket to qualify it as a "pattern".
  // A single trip's score isn't enough to call a behavioural trend.
  const qualified = new Map<number, number>();
  for (const [hour, scores] of byHour.entries()) {
    if (scores.length >= 2) {
      const avg = scores.reduce((a, b) => a + b, 0) / scores.length;
      qualified.set(hour, avg);
    }
  }
  if (qualified.size < 2) {
    return {
      bestHour: null, bestHourAvgScore: 0,
      worstHour: null, worstHourAvgScore: 0,
      sampleHours: qualified.size,
    };
  }
  let bestH = -1, worstH = -1;
  let bestAvg = -Infinity, worstAvg = Infinity;
  for (const [h, avg] of qualified.entries()) {
    if (avg > bestAvg) { bestH = h; bestAvg = avg; }
    if (avg < worstAvg) { worstH = h; worstAvg = avg; }
  }
  return {
    bestHour: bestH,
    bestHourAvgScore: bestAvg,
    worstHour: worstH,
    worstHourAvgScore: worstAvg,
    sampleHours: qualified.size,
  };
}

// ── Tier 2: anomaly detection ───────────────────────────────────

export type AnomalySeverity = "none" | "mild" | "strong";

export interface AnomalyResult {
  zScore: number;
  severity: AnomalySeverity;
  aboveBaseline: boolean;
}

export function detectScoreAnomaly(
  history: TripSummary[],
  currentTrip: TripSummary,
): AnomalyResult {
  if (history.length < 3) {
    return { zScore: 0, severity: "none", aboveBaseline: false };
  }
  const summary = computeScoreSummary(history);
  if (summary.stddev < 0.01) {
    return { zScore: 0, severity: "none", aboveBaseline: false };
  }
  const z = (currentTrip.score - summary.mean) / summary.stddev;
  const absZ = Math.abs(z);
  let severity: AnomalySeverity;
  if (absZ < 1.5) severity = "none";
  else if (absZ < 2.5) severity = "mild";
  else severity = "strong";
  return { zScore: z, severity, aboveBaseline: z > 0 };
}

// ── Narrative insights ──────────────────────────────────────────

export interface CoachingInsight {
  headline: string;
  detail?: string;
  // Priority bands:
  //   100+ alerts (strong anomalies, crashes)
  //    50-99 noteworthy trends
  //     0-49 ambient observations
  priority: number;
}

/// Priority-sorted insights for the driver-detail UI. Mirror of
/// `summarizeForDriver` in lib/intelligence/trends.dart — keep
/// thresholds + headlines aligned with the phone app's English
/// variants so a fleet manager and driver see the same wording.
export function summarizeForDriver(
  history: TripSummary[],
): CoachingInsight[] {
  const out: CoachingInsight[] = [];
  if (history.length === 0) return out;

  const summary = computeScoreSummary(history);
  const trend = computeScoreTrend(history);
  const rates = computeEventRates(history);
  const timeOfDay = computeTimeOfDayPattern(history);

  // Trend-direction insights (medium priority)
  if (trend.direction === "improving") {
    out.push({
      headline: "Driver's score is improving",
      detail: `Average is trending up by ${trend.slopePerTrip.toFixed(1)} pts per trip across the last ${trend.sampleCount} trips.`,
      priority: 70,
    });
  } else if (trend.direction === "degrading") {
    out.push({
      headline: "Driver's scores are slipping",
      detail: `Average is trending down by ${Math.abs(trend.slopePerTrip).toFixed(1)} pts per trip — worth a look at recent harsh-event patterns.`,
      priority: 80,
    });
  } else if (trend.direction === "stable") {
    out.push({
      headline: "Consistent driving",
      detail: `Scores have been steady over the last ${trend.sampleCount} trips (avg ${Math.round(summary.mean)}).`,
      priority: 30,
    });
  }

  // Recent anomaly (highest priority when present)
  if (history.length >= 4) {
    const mostRecent = history.reduce((a, b) => (a.date > b.date ? a : b));
    const priorTrips = history.filter((t) => t.date !== mostRecent.date);
    const anomaly = detectScoreAnomaly(priorTrips, mostRecent);
    if (anomaly.severity === "strong") {
      out.push({
        headline: anomaly.aboveBaseline
          ? "Best trip in a while"
          : "Noticeably rough trip",
        detail: `This trip scored ${mostRecent.score} vs ${Math.round(summary.mean)} average (z = ${anomaly.zScore.toFixed(1)}).`,
        priority: anomaly.aboveBaseline ? 60 : 110,
      });
    } else if (anomaly.severity === "mild") {
      out.push({
        headline: anomaly.aboveBaseline
          ? "Better than typical"
          : "Slightly below average",
        detail: `Score ${mostRecent.score} vs average ${Math.round(summary.mean)}.`,
        priority: 45,
      });
    }
  }

  // Time-of-day pattern
  if (timeOfDay.bestHour !== null && timeOfDay.worstHour !== null) {
    const gap = timeOfDay.bestHourAvgScore - timeOfDay.worstHourAvgScore;
    if (gap >= 8) {
      out.push({
        headline: "Drives better at certain times",
        detail: `Trips starting at ${fmtHour(timeOfDay.bestHour)} average ${Math.round(timeOfDay.bestHourAvgScore)}; ${fmtHour(timeOfDay.worstHour)} trips average ${Math.round(timeOfDay.worstHourAvgScore)}.`,
        priority: 40,
      });
    }
  }

  // Event-rate observations
  if (rates.brakesPer100Km > 5) {
    out.push({
      headline: "Hard braking is the most common event",
      detail: `${rates.brakesPer100Km.toFixed(1)} hard brakes per 100 km — look for opportunities to coach on anticipating stops earlier.`,
      priority: 55,
    });
  }
  if (rates.crashesPer100Km > 0) {
    out.push({
      headline: "Crash-level event recorded",
      detail: `${rates.crashesPer100Km.toFixed(2)} crash events per 100 km. Each one is a serious incident — review the affected trips.`,
      priority: 120,
    });
  }

  // High-priority first for the UI
  out.sort((a, b) => b.priority - a.priority);
  return out;
}

/// "5pm" / "7am" — matches the phone app's _fmtHour exactly so
/// insights wording stays identical.
function fmtHour(h: number): string {
  const norm = ((h % 24) + 24) % 24;
  if (norm === 0) return "12am";
  if (norm < 12) return `${norm}am`;
  if (norm === 12) return "12pm";
  return `${norm - 12}pm`;
}
