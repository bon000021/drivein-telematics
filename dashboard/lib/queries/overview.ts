// Fleet Overview data shape + loader.
//
// Same function is called from the server (initial render in
// `app/(app)/page.tsx`) and from the client (SWR hook in
// `components/overview/use-overview.ts`). The Supabase client is
// passed in so it works in either context — server passes the
// server-side client (cookie-aware), browser passes the browser
// client (also cookie-aware via document.cookie).
//
// Three small queries fire in parallel rather than one big join:
//   1. fleet_overview_drivers view → driver rows with 7d aggregates
//   2. trips count + avg score for KPI tiles
//   3. recent trips list (5 most recent for this fleet)
//
// All RLS-scoped to the requesting user's fleet membership. The
// `fleetId` argument is the active fleet to scope by — derived
// from the viewer in the caller, not trusted from the URL.

import type { SupabaseClient } from "@supabase/supabase-js";

// ── Row types ────────────────────────────────────────────────────

export type OverviewDriverRow = {
  driver_id: string;
  driver_name: string;
  vehicle_class: string;
  trips_7d: number;
  avg_score_7d: number | null;
  avg_score_prev_7d: number | null;
  last_active_at: string | null;
};

export type OverviewRecentTrip = {
  trip_id: string;
  driver_id: string;
  driver_name: string;
  started_at: string;
  ended_at: string;
  score: number;
  distance_km: number | null;
  duration_seconds: number | null;
};

export type OverviewKpis = {
  tripsThisWeek: number;
  activeDriversCount: number;
  totalDrivers: number;
  fleetAvgScore7d: number | null;
};

export type OverviewData = {
  kpis: OverviewKpis;
  drivers: OverviewDriverRow[];
  recentTrips: OverviewRecentTrip[];
};

// ── Loader ───────────────────────────────────────────────────────

export async function loadOverview(
  supabase: SupabaseClient,
  fleetId: string,
): Promise<OverviewData> {
  // Fire all three queries in parallel — they share a Supabase
  // connection but PostgREST handles each request independently.
  const [driversResp, recentTripsResp, weekTripsResp] = await Promise.all([
    supabase
      .from("fleet_overview_drivers")
      .select(
        "driver_id, driver_name, vehicle_class, trips_7d, avg_score_7d, avg_score_prev_7d, last_active_at",
      )
      .eq("fleet_id", fleetId),
    // Recent trips strip — most recent 5 across the fleet, joined
    // with driver name for display. PostgREST embeds the foreign-key
    // join via `drivers(name)`.
    supabase
      .from("trips")
      .select(
        "trip_id, driver_id, started_at, ended_at, score, distance_km, duration_seconds, drivers(name)",
      )
      .eq("fleet_id", fleetId)
      .order("started_at", { ascending: false })
      .limit(5),
    // 7-day trip rows — we compute count + avg score in JS to avoid
    // a second view. Small payload (a few dozen rows for a pilot
    // fleet) so this stays cheap.
    supabase
      .from("trips")
      .select("score, driver_id")
      .eq("fleet_id", fleetId)
      .gte(
        "started_at",
        new Date(Date.now() - 7 * 24 * 60 * 60 * 1000).toISOString(),
      ),
  ]);

  if (driversResp.error) throw driversResp.error;
  if (recentTripsResp.error) throw recentTripsResp.error;
  if (weekTripsResp.error) throw weekTripsResp.error;

  const drivers = (driversResp.data ?? []) as OverviewDriverRow[];

  // Normalise the recent-trips rows — PostgREST returns the embed
  // as an object (or null) on a to-one FK; defensively narrow.
  const recentTrips: OverviewRecentTrip[] = (recentTripsResp.data ?? []).map(
    (row) => {
      const driverEmbed = Array.isArray(row.drivers) ? row.drivers[0] : row.drivers;
      return {
        trip_id: row.trip_id as string,
        driver_id: row.driver_id as string,
        driver_name:
          (driverEmbed?.name as string | undefined) ?? "(unknown driver)",
        started_at: row.started_at as string,
        ended_at: row.ended_at as string,
        score: row.score as number,
        distance_km: row.distance_km as number | null,
        duration_seconds: row.duration_seconds as number | null,
      };
    },
  );

  // KPI tiles from the 7-day window.
  const weekTrips = (weekTripsResp.data ?? []) as Array<{
    score: number;
    driver_id: string;
  }>;
  const tripsThisWeek = weekTrips.length;
  const activeDriversCount = new Set(weekTrips.map((t) => t.driver_id)).size;
  const fleetAvgScore7d =
    weekTrips.length === 0
      ? null
      : weekTrips.reduce((sum, t) => sum + t.score, 0) / weekTrips.length;

  return {
    kpis: {
      tripsThisWeek,
      activeDriversCount,
      totalDrivers: drivers.length,
      fleetAvgScore7d,
    },
    drivers,
    recentTrips,
  };
}
