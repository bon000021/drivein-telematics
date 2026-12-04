// DriveIn admin queries — cross-fleet reads that require the
// admin RLS bypass policies from migration 009. The
// loadViewer().isDriveInAdmin gate happens at the layout level;
// these helpers assume the viewer is already an admin.

import type { SupabaseClient } from "@supabase/supabase-js";

export type AdminFleetRow = {
  fleet_id: string;
  fleet_name: string;
  /// 6-character join code (migration 013). Shown so an admin can
  /// copy it to send to a fleet manager / driver during onboarding.
  join_code: string | null;
  created_at: string;
  // Cross-fleet KPIs computed client-side from a single trips +
  // drivers query — small enough at pilot scale (a few fleets,
  // each with a few drivers and a few hundred trips). Move to a
  // SQL view if this list crosses ~100 fleets.
  driver_count: number;        // active only
  trips_7d: number;
  trips_total: number;
  avg_score_7d: number | null;
  last_trip_at: string | null;
};

const SEVEN_DAYS_MS = 7 * 24 * 60 * 60 * 1000;

export async function loadAdminFleetList(
  supabase: SupabaseClient,
): Promise<AdminFleetRow[]> {
  // Three queries in parallel; aggregate client-side.
  const [fleetsResp, driversResp, tripsResp] = await Promise.all([
    supabase
      .from("fleets")
      .select("id, name, join_code, created_at")
      .order("created_at", { ascending: true }),
    supabase
      .from("drivers")
      .select("id, fleet_id, deleted_at"),
    supabase
      .from("trips")
      .select("trip_id, fleet_id, started_at, score"),
  ]);

  if (fleetsResp.error) throw fleetsResp.error;
  if (driversResp.error) throw driversResp.error;
  if (tripsResp.error) throw tripsResp.error;

  const fleets = (fleetsResp.data ?? []) as Array<{
    id: string;
    name: string;
    join_code: string | null;
    created_at: string;
  }>;
  const drivers = (driversResp.data ?? []) as Array<{
    id: string;
    fleet_id: string;
    deleted_at: string | null;
  }>;
  const trips = (tripsResp.data ?? []) as Array<{
    trip_id: string;
    fleet_id: string;
    started_at: string;
    score: number;
  }>;

  const cutoff = Date.now() - SEVEN_DAYS_MS;

  // Bucket by fleet for O(N) aggregation.
  const driverCountByFleet = new Map<string, number>();
  for (const d of drivers) {
    if (d.deleted_at !== null) continue;
    driverCountByFleet.set(
      d.fleet_id,
      (driverCountByFleet.get(d.fleet_id) ?? 0) + 1,
    );
  }

  const totalsByFleet = new Map<string, {
    total: number;
    last7d: number;
    sumScore7d: number;
    countScore7d: number;
    lastTs: number;
  }>();
  for (const t of trips) {
    const startedTs = new Date(t.started_at).getTime();
    const isRecent = startedTs >= cutoff;
    const bucket = totalsByFleet.get(t.fleet_id) ?? {
      total: 0, last7d: 0, sumScore7d: 0, countScore7d: 0, lastTs: 0,
    };
    bucket.total++;
    if (isRecent) {
      bucket.last7d++;
      bucket.sumScore7d += t.score;
      bucket.countScore7d++;
    }
    if (startedTs > bucket.lastTs) bucket.lastTs = startedTs;
    totalsByFleet.set(t.fleet_id, bucket);
  }

  return fleets.map((f) => {
    const t = totalsByFleet.get(f.id);
    return {
      fleet_id: f.id,
      fleet_name: f.name,
      join_code: f.join_code,
      created_at: f.created_at,
      driver_count: driverCountByFleet.get(f.id) ?? 0,
      trips_total: t?.total ?? 0,
      trips_7d: t?.last7d ?? 0,
      avg_score_7d:
        t && t.countScore7d > 0 ? t.sumScore7d / t.countScore7d : null,
      last_trip_at: t && t.lastTs > 0 ? new Date(t.lastTs).toISOString() : null,
    };
  });
}
