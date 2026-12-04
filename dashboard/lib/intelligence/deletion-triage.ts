// Trip-deletion request triage. Given the candidate trip's measurable
// signals, pre-classifies the manager-review priority so the dashboard
// can render a recommendation chip. Identical algorithm + signal names
// will live in `lib/intelligence/deletion_triage.dart` on the phone,
// which is where the recommendation is computed at request time. The
// dashboard's copy exists for two reasons:
//   1. Re-triage on display (the schema stores the recommendation but
//      we may want to validate against current rules).
//   2. Batch re-triage if the rules ever change — we can sweep historic
//      pending rows and reclassify them server-side.
//
// Rules are intentionally simple + first-match-wins. Tuning happens via
// the priority list below; don't add ML or thresholds-per-driver until
// we have fleet data showing the simple rules aren't enough.

// ── Signals consumed by the triage ──────────────────────────────────

export interface TripDeletionSignals {
  distanceKm: number;
  maxSpeedKmh: number;
  durationSeconds: number;
  harshEventCount: number; // braking + accel + turns
  speedingSeconds: number;
  crashCount: number;
}

export type DeletionRecommendation =
  | "safe_to_approve"
  | "review_first"
  | "no_recommendation";

export interface DeletionTriageResult {
  recommendation: DeletionRecommendation;
  // The rule that fired. Stored in `recommendation_signals.matched_rule`
  // so future analysis can audit which rules drive most triage outcomes.
  matchedRule: string;
  // Echoed signals so we don't have to re-fetch the trip later to
  // explain a recommendation. Goes verbatim into
  // `recommendation_signals` jsonb.
  signals: TripDeletionSignals;
}

// ── Rule table (priority order, first match wins) ───────────────────

/**
 * Classify a deletion request from the trip's measurable signals.
 *
 * | Rule                  | Recommendation     | Trigger                                                          |
 * |-----------------------|--------------------|------------------------------------------------------------------|
 * | `crash`               | `review_first`     | crashCount > 0 (any crash MUST be reviewed before deletion)      |
 * | `safe_walking`        | `safe_to_approve`  | distance < 0.3 km AND maxSpeed < 8 km/h (likely walking only)    |
 * | `safe_short`          | `safe_to_approve`  | duration < 60s (accidental Start/Stop)                           |
 * | `safe_quiet_short`    | `safe_to_approve`  | distance < 1 km AND zero harsh events AND zero speeding          |
 * | `multiple_harsh`      | `review_first`     | harsh event count >= 3 (real coaching opportunity)               |
 * | `substantial_trip`    | `review_first`     | distance >= 5 km (manager should know what's being removed)      |
 * | `default`             | `no_recommendation`| (middle ground; manager decides without a chip pushing them)     |
 *
 * Crash takes priority over the safe-* rules: a 100m, 7 km/h trip that
 * recorded a crash event is still worth a human look.
 */
export function classifyDeletionRequest(
  s: TripDeletionSignals,
): DeletionTriageResult {
  // 1. Any crash — manager must look. Beats every "safe" rule.
  if (s.crashCount > 0) {
    return result("review_first", "crash", s);
  }

  // 2. Safe-to-approve: walking-only (very short + very slow).
  if (s.distanceKm < 0.3 && s.maxSpeedKmh < 8) {
    return result("safe_to_approve", "safe_walking", s);
  }

  // 3. Safe-to-approve: trivially-short duration.
  if (s.durationSeconds < 60) {
    return result("safe_to_approve", "safe_short", s);
  }

  // 4. Safe-to-approve: short trip with nothing actionable to keep.
  if (
    s.distanceKm < 1 &&
    s.harshEventCount === 0 &&
    s.speedingSeconds === 0
  ) {
    return result("safe_to_approve", "safe_quiet_short", s);
  }

  // 5. Review-first: multiple harsh events — real coaching signal.
  if (s.harshEventCount >= 3) {
    return result("review_first", "multiple_harsh", s);
  }

  // 6. Review-first: substantial trip distance.
  if (s.distanceKm >= 5) {
    return result("review_first", "substantial_trip", s);
  }

  return result("no_recommendation", "default", s);
}

function result(
  recommendation: DeletionRecommendation,
  matchedRule: string,
  signals: TripDeletionSignals,
): DeletionTriageResult {
  return { recommendation, matchedRule, signals };
}
