// Loads excluded trips for a driver. Used by the driver-detail
// "Excluded trips" collapsed section so the manager can review what
// they've previously excluded and restore any of them.
//
// Active (non-excluded) trips for the same driver flow through
// `loadDriverDetail` and that query already filters on
// `excluded_at is null`. This is the reverse view — only excluded.

import type { SupabaseClient } from "@supabase/supabase-js";

export type ExcludedTrip = {
  trip_id: string;
  started_at: string;
  ended_at: string;
  score: number | null;
  distance_km: number | null;
  duration_seconds: number | null;
  excluded_at: string;
  excluded_by: string | null;
  exclusion_reason: string | null;
};

export async function loadExcludedTripsForDriver(
  supabase: SupabaseClient,
  driverId: string,
  opts: { limit?: number } = {},
): Promise<ExcludedTrip[]> {
  const { limit = 50 } = opts;
  const { data, error } = await supabase
    .from("trips")
    .select(
      "trip_id, started_at, ended_at, score, distance_km, duration_seconds, " +
        "excluded_at, excluded_by, exclusion_reason",
    )
    .eq("driver_id", driverId)
    .not("excluded_at", "is", null)
    .order("excluded_at", { ascending: false })
    .limit(limit);
  if (error) throw error;
  return (data ?? []) as unknown as ExcludedTrip[];
}
