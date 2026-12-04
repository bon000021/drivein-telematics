// Cross-fleet analytics — one big query, four chart-shaped
// outputs aggregated client-side. Pilot-scale trip volume is
// small enough that this is fine in-process; SQL views later
// when it isn't.

import type { SupabaseClient } from "@supabase/supabase-js";

const ANALYTICS_DAYS = 30;

export type DailyVolumeBucket = {
  date: string;             // 'YYYY-MM-DD' (UTC date)
  // keyed by fleet name → trip count that day
  [fleetName: string]: string | number;
};

export type ScoreBucket = {
  bucket: string;           // e.g. '60-69'
  count: number;
};

export type FleetCrashRate = {
  fleet_id: string;
  fleet_name: string;
  total_trips: number;
  crash_trips: number;
  rate_per_1000: number;
};

export type VersionShare = {
  version: string;
  count: number;
};

export type AdminAnalytics = {
  dailyVolume: DailyVolumeBucket[];
  fleetNames: string[];     // for the stacked-bar legend order
  scoreDistribution: ScoreBucket[];
  crashRates: FleetCrashRate[];
  versionDistribution: VersionShare[];
  sampleSize: number;       // total trips counted
};

export async function loadAdminAnalytics(
  supabase: SupabaseClient,
): Promise<AdminAnalytics> {
  const sinceIso = new Date(
    Date.now() - ANALYTICS_DAYS * 24 * 60 * 60 * 1000,
  ).toISOString();

  const [fleetsResp, tripsResp] = await Promise.all([
    supabase.from("fleets").select("id, name"),
    supabase
      .from("trips")
      .select("fleet_id, started_at, score, counts, app_version")
      .gte("started_at", sinceIso),
  ]);

  if (fleetsResp.error) throw fleetsResp.error;
  if (tripsResp.error) throw tripsResp.error;

  const fleets = (fleetsResp.data ?? []) as Array<{
    id: string;
    name: string;
  }>;
  const fleetNameById = new Map(fleets.map((f) => [f.id, f.name]));
  const fleetNames = fleets.map((f) => f.name);

  const trips = (tripsResp.data ?? []) as Array<{
    fleet_id: string;
    started_at: string;
    score: number;
    counts: Record<string, number> | null;
    app_version: string | null;
  }>;

  // ── 1. Daily volume stacked by fleet ────────────────────────
  // Pre-seed every day in the window so the chart x-axis is
  // continuous even on days no fleet ran a trip.
  const dailyMap = new Map<string, DailyVolumeBucket>();
  for (let d = 0; d < ANALYTICS_DAYS; d++) {
    const ts = Date.now() - (ANALYTICS_DAYS - 1 - d) * 24 * 60 * 60 * 1000;
    const key = isoDate(new Date(ts));
    const bucket: DailyVolumeBucket = { date: key };
    for (const name of fleetNames) bucket[name] = 0;
    dailyMap.set(key, bucket);
  }
  for (const t of trips) {
    const key = isoDate(new Date(t.started_at));
    const bucket = dailyMap.get(key);
    if (!bucket) continue;
    const name = fleetNameById.get(t.fleet_id);
    if (!name) continue;
    bucket[name] = ((bucket[name] as number) ?? 0) + 1;
  }
  const dailyVolume = Array.from(dailyMap.values()).sort((a, b) =>
    a.date.localeCompare(b.date),
  );

  // ── 2. Score distribution histogram ─────────────────────────
  // 10-pt buckets 0-9, 10-19, ..., 90-100.
  const scoreBuckets: ScoreBucket[] = Array.from({ length: 10 }, (_, i) => ({
    bucket: i === 9 ? "90-100" : `${i * 10}-${i * 10 + 9}`,
    count: 0,
  }));
  for (const t of trips) {
    const idx = Math.max(0, Math.min(9, Math.floor(t.score / 10)));
    scoreBuckets[idx].count++;
  }

  // ── 3. Crash rate per 1000 trips per fleet ──────────────────
  const perFleet = new Map<string, { total: number; crash: number }>();
  for (const t of trips) {
    const b = perFleet.get(t.fleet_id) ?? { total: 0, crash: 0 };
    b.total++;
    if ((t.counts?.crash ?? 0) > 0) b.crash++;
    perFleet.set(t.fleet_id, b);
  }
  const crashRates: FleetCrashRate[] = fleets.map((f) => {
    const b = perFleet.get(f.id) ?? { total: 0, crash: 0 };
    return {
      fleet_id: f.id,
      fleet_name: f.name,
      total_trips: b.total,
      crash_trips: b.crash,
      rate_per_1000: b.total > 0 ? (b.crash / b.total) * 1000 : 0,
    };
  });

  // ── 4. App version adoption ─────────────────────────────────
  const versionMap = new Map<string, number>();
  for (const t of trips) {
    const v = t.app_version ?? "(unknown)";
    versionMap.set(v, (versionMap.get(v) ?? 0) + 1);
  }
  const versionDistribution: VersionShare[] = Array.from(versionMap.entries())
    .map(([version, count]) => ({ version, count }))
    .sort((a, b) => b.count - a.count);

  return {
    dailyVolume,
    fleetNames,
    scoreDistribution: scoreBuckets,
    crashRates,
    versionDistribution,
    sampleSize: trips.length,
  };
}

function isoDate(d: Date): string {
  return d.toISOString().slice(0, 10);
}
