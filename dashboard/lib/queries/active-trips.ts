// In-progress trips visible to fleet managers + admins. The phone
// app POSTs an UPSERT every ~30s during a trip (see
// lib/services/upload/active_trip_client.dart) and DELETEs on trip
// end. RLS scopes rows to viewer's fleets.
//
// Staleness filter: rows older than 5 minutes are treated as
// "the phone died / lost the cleanup race" and excluded from the
// dashboard view. The rows themselves stay in the DB; a future
// scheduled Edge Function can purge them.

import type { SupabaseClient } from "@supabase/supabase-js";

export type ActiveTrip = {
  driver_id: string;
  fleet_id: string;
  started_at: string;
  distance_km: number | null;
  last_lat: number | null;
  last_lng: number | null;
  last_heartbeat_at: string;
  // Joined for display.
  driver: { name: string } | null;
  fleet: { name: string } | null;
};

/// 5 minutes — picked to be 10× the 30-second heartbeat interval, so
/// we accommodate a couple of missed pings (offline window, sensor
/// stall) without flickering the banner. Any longer and stuck rows
/// from crashed phones would clutter the view.
const STALENESS_MS = 5 * 60 * 1000;

/**
 * Active trips for the viewer, freshest first. Optionally scoped to a
 * single fleet (admin pre-filter); otherwise RLS returns the union of
 * the viewer's fleets.
 */
export async function loadActiveTrips(
  supabase: SupabaseClient,
  opts: { fleetId?: string | null } = {},
): Promise<ActiveTrip[]> {
  const { fleetId = null } = opts;
  let q = supabase
    .from("active_trips")
    .select(
      `driver_id, fleet_id, started_at, distance_km, last_lat, last_lng,
       last_heartbeat_at,
       driver:drivers ( name ),
       fleet:fleets ( name )`,
    )
    .order("started_at", { ascending: true });
  if (fleetId) q = q.eq("fleet_id", fleetId);
  const { data, error } = await q;
  if (error) throw error;
  const rows = (data ?? []) as unknown as ActiveTrip[];
  // Client-side staleness filter — cheaper than a Postgres view that
  // recomputes the cutoff on every query, and tolerant of clock skew.
  const cutoffMs = Date.now() - STALENESS_MS;
  return rows.filter((r) => {
    const t = Date.parse(r.last_heartbeat_at);
    return Number.isFinite(t) && t > cutoffMs;
  });
}
