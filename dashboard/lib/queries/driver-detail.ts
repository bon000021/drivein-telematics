// Per-driver detail data loader.
//
// Two queries:
//   1. drivers row → name + vehicle_class + fleet_id (verifies the
//      driver exists AND that the caller can see them per RLS)
//   2. trips for this driver, last 30 days → feeds the score
//      trajectory chart, recent trips list, harsh-event map, AND
//      the trends.ts analytics that produce the insights
//
// The `events` jsonb column is pulled with the trip rows — used by
// the harsh-event map to plot pin locations. Most trips have 0-5
// events so this is small.

import type { SupabaseClient } from "@supabase/supabase-js";
import type { TripSummary } from "@/lib/intelligence/trends";

export type DriverDetailDriver = {
  id: string;
  fleet_id: string;
  name: string;
  vehicle_class: string;
  deleted_at: string | null;
};

export type DriverTripEvent = {
  at: string;            // ISO8601
  lat: number | null;
  lng: number | null;
  type: string;          // 'BRAKE' | 'ACCEL' | 'TURN' | 'CRASH'
  severity: number;      // 1 / 2 / 3
  speed_kmh: number | null;
  kept: boolean;
};

export type DriverDetailTrip = {
  trip_id: string;
  started_at: string;
  ended_at: string;
  score: number;
  distance_km: number | null;
  duration_seconds: number | null;
  max_speed_kmh: number | null;
  subscores: Record<string, number> | null;
  counts: Record<string, number> | null;
  events: DriverTripEvent[] | null;
  vehicle_class: string | null;
};

export type DriverDetailData = {
  driver: DriverDetailDriver;
  trips: DriverDetailTrip[];
  // Pre-mapped to the shape trends.ts wants — saves the UI from
  // doing it. Same trips, just translated for the analytics layer.
  tripSummaries: TripSummary[];
};

const THIRTY_DAYS_MS = 30 * 24 * 60 * 60 * 1000;

export async function loadDriverDetail(
  supabase: SupabaseClient,
  driverId: string,
): Promise<DriverDetailData | null> {
  // Both queries in parallel.
  const [driverResp, tripsResp] = await Promise.all([
    supabase
      .from("drivers")
      .select("id, fleet_id, name, vehicle_class, deleted_at")
      .eq("id", driverId)
      .maybeSingle(),
    supabase
      .from("trips")
      .select(
        "trip_id, started_at, ended_at, score, distance_km, duration_seconds, max_speed_kmh, subscores, counts, events, vehicle_class",
      )
      .eq("driver_id", driverId)
      // Excluded trips are surveyed via loadExcludedTripsForDriver
      // and rendered in a separate "Excluded trips" section — they
      // don't count toward the score chart, the avg, or the trip list.
      .is("excluded_at", null)
      .gte(
        "started_at",
        new Date(Date.now() - THIRTY_DAYS_MS).toISOString(),
      )
      .order("started_at", { ascending: false }),
  ]);

  if (driverResp.error) throw driverResp.error;
  if (tripsResp.error) throw tripsResp.error;
  if (!driverResp.data) return null;

  const driver = driverResp.data as DriverDetailDriver;
  const trips = (tripsResp.data ?? []) as DriverDetailTrip[];

  return {
    driver,
    trips,
    tripSummaries: trips.map(toTripSummary),
  };
}

/// Translate a Supabase `trips` row into the shape trends.ts wants.
/// Subscores + counts live in jsonb so we have to spread them; missing
/// fields default to safe values that won't poison the analytics.
function toTripSummary(t: DriverDetailTrip): TripSummary {
  const counts = t.counts ?? {};
  const subs = t.subscores ?? {};
  const started = new Date(t.started_at);
  return {
    date: started,
    score: t.score,
    seconds: t.duration_seconds ?? 0,
    distanceKm: t.distance_km ?? 0,
    maxSpeed: t.max_speed_kmh ?? 0,
    harshBraking: numFrom(counts, "brake"),
    harshAccel: numFrom(counts, "accel"),
    sharpTurns: numFrom(counts, "turn"),
    speedingCount: numFrom(counts, "speeding_seconds"),
    crashCount: numFrom(counts, "crash"),
    smoothnessScore: numFrom(subs, "smoothness", 100),
    speedScore: numFrom(subs, "speed", 100),
    contextScore: numFrom(subs, "context", 100),
    consistencyScore: numFrom(subs, "consistency", 100),
    tripHour: started.getHours(),
    speedingSeconds: numFrom(counts, "speeding_seconds"),
  };
}

function numFrom(obj: Record<string, number>, key: string, fallback = 0): number {
  const v = obj[key];
  return typeof v === "number" ? v : fallback;
}
