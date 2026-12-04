// Per-trip detail data loader.
//
// One query: the full `trips` row (with events jsonb + route_polyline)
// joined to the driver name. RLS already scopes this to the viewer's
// fleet — a viewer hitting a trip they can't see gets null and the
// page 404s.

import type { SupabaseClient } from "@supabase/supabase-js";

export type TripDetailEvent = {
  at: string;            // ISO8601
  lat: number | null;
  lng: number | null;
  type: string;          // 'BRAKE' | 'ACCEL' | 'TURN' | 'CRASH'
  severity: number;
  speed_kmh: number | null;
  kept: boolean;
};

export type TripDetailData = {
  trip_id: string;
  driver_id: string;
  driver_name: string;
  fleet_id: string;
  started_at: string;
  ended_at: string;
  score: number;
  distance_km: number | null;
  duration_seconds: number | null;
  max_speed_kmh: number | null;
  subscores: Record<string, number> | null;
  counts: Record<string, number> | null;
  events: TripDetailEvent[] | null;
  route_polyline: string | null;
  vehicle_class: string | null;
  app_version: string | null;
  excluded_at: string | null;
  excluded_by: string | null;
  exclusion_reason: string | null;
};

export async function loadTripDetail(
  supabase: SupabaseClient,
  tripId: string,
): Promise<TripDetailData | null> {
  const { data, error } = await supabase
    .from("trips")
    .select(
      "trip_id, driver_id, fleet_id, started_at, ended_at, score, distance_km, duration_seconds, max_speed_kmh, subscores, counts, events, route_polyline, vehicle_class, app_version, excluded_at, excluded_by, exclusion_reason, drivers(name)",
    )
    .eq("trip_id", tripId)
    .maybeSingle();

  if (error) throw error;
  if (!data) return null;

  // PostgREST embeds the to-one FK as an object (or null on some
  // versions, an array on others). Defensively narrow.
  const driverEmbed = Array.isArray(data.drivers) ? data.drivers[0] : data.drivers;

  return {
    trip_id: data.trip_id as string,
    driver_id: data.driver_id as string,
    driver_name: (driverEmbed?.name as string | undefined) ?? "(unknown driver)",
    fleet_id: data.fleet_id as string,
    started_at: data.started_at as string,
    ended_at: data.ended_at as string,
    score: data.score as number,
    distance_km: data.distance_km as number | null,
    duration_seconds: data.duration_seconds as number | null,
    max_speed_kmh: data.max_speed_kmh as number | null,
    subscores: data.subscores as Record<string, number> | null,
    counts: data.counts as Record<string, number> | null,
    events: data.events as TripDetailEvent[] | null,
    route_polyline: data.route_polyline as string | null,
    vehicle_class: data.vehicle_class as string | null,
    app_version: data.app_version as string | null,
    excluded_at: data.excluded_at as string | null,
    excluded_by: data.excluded_by as string | null,
    exclusion_reason: data.exclusion_reason as string | null,
  };
}
