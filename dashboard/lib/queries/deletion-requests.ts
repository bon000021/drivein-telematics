// Loads pending + recently-resolved trip-deletion requests for the
// /requests page. Joined with the trip + driver so the manager can
// see what they're approving without an extra round trip per row.
//
// RLS-scoped — the dashboard's logged-in user can only see requests
// for fleets they belong to (or all of them, if they're a DriveIn
// admin). See migrations/010_trip_deletion_requests.sql.

import type { SupabaseClient } from "@supabase/supabase-js";

export type DeletionRequest = {
  id: string;
  trip_id: string;
  driver_id: string;
  fleet_id: string;
  reason: string | null;
  recommendation: "safe_to_approve" | "review_first" | "no_recommendation";
  recommendation_signals: Record<string, unknown> | null;
  status: "pending" | "approved" | "rejected";
  resolved_by: string | null;
  resolved_at: string | null;
  created_at: string;
  // Joined trip + driver fields so the row can render without a
  // second fetch. trip may be null if the trip was hard-deleted (e.g.
  // the request was already approved and the cascade ran) — the row
  // is retained for audit even when the trip is gone.
  trip: {
    started_at: string;
    ended_at: string;
    score: number | null;
    distance_km: number | null;
    duration_seconds: number | null;
    max_speed_kmh: number | null;
  } | null;
  driver: { name: string } | null;
  fleet: { name: string } | null;
};

/**
 * Returns deletion requests, newest first. Pending requests are
 * returned first regardless of date so the manager's queue stays
 * actionable; resolved rows trail behind for context.
 *
 * When `fleetId` is null, returns across every fleet the viewer can
 * see (admin path). When provided, filters server-side to that fleet.
 */
export async function loadDeletionRequests(
  supabase: SupabaseClient,
  opts: { fleetId?: string | null; limit?: number } = {},
): Promise<DeletionRequest[]> {
  const { fleetId = null, limit = 100 } = opts;

  let q = supabase
    .from("trip_deletion_requests")
    .select(
      `id, trip_id, driver_id, fleet_id, reason, recommendation,
       recommendation_signals, status, resolved_by, resolved_at, created_at,
       trip:trips ( started_at, ended_at, score, distance_km,
                    duration_seconds, max_speed_kmh ),
       driver:drivers ( name ),
       fleet:fleets ( name )`,
    )
    // Pending first via status sort (lexicographic: approved < pending
    // < rejected — invert so pending bubbles up). Cheap synthetic ordering.
    .order("status", { ascending: true })
    .order("created_at", { ascending: false })
    .limit(limit);

  if (fleetId) q = q.eq("fleet_id", fleetId);

  const { data, error } = await q;
  if (error) throw error;
  return (data ?? []) as unknown as DeletionRequest[];
}

/**
 * Cheap count-only query for the sidebar badge.
 */
export async function countPendingDeletionRequests(
  supabase: SupabaseClient,
  opts: { fleetId?: string | null } = {},
): Promise<number> {
  let q = supabase
    .from("trip_deletion_requests")
    .select("id", { count: "exact", head: true })
    .eq("status", "pending");
  if (opts.fleetId) q = q.eq("fleet_id", opts.fleetId);
  const { count, error } = await q;
  if (error) throw error;
  return count ?? 0;
}
