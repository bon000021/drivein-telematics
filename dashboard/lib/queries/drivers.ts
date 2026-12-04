// Driver-management list query. Fetches every driver in a fleet
// with the additional fields the management UI needs (created_at
// for sort, phone for display) — superset of what the Overview
// page's fleet_overview_drivers view returns.

import type { SupabaseClient } from "@supabase/supabase-js";

export type ManagedDriver = {
  id: string;
  fleet_id: string;
  name: string;
  phone: string | null;
  email: string | null;
  vehicle_class: string;
  created_at: string;
  deleted_at: string | null;
  /// 'pending' = phone self-registered at fleet join, awaiting manager
  /// approval. 'approved' = manager-created or manager-approved.
  approval_status: "pending" | "approved";
};

/// Returns ACTIVE drivers only (deleted_at is null). Soft-deleted
/// drivers are hidden from the management list; their per-driver
/// detail page is still reachable via direct URL — see
/// loadDriverDetail in driver-detail.ts which does NOT filter so
/// historical bookmarks keep working.
export async function loadDriversForFleet(
  supabase: SupabaseClient,
  fleetId: string,
): Promise<ManagedDriver[]> {
  const { data, error } = await supabase
    .from("drivers")
    .select(
      "id, fleet_id, name, phone, email, vehicle_class, created_at, deleted_at, approval_status",
    )
    .eq("fleet_id", fleetId)
    .is("deleted_at", null)
    // Pending self-registrations bubble to the top so a waiting driver
    // is the first thing the manager sees.
    .order("approval_status", { ascending: false })
    .order("created_at", { ascending: false });

  if (error) throw error;
  return (data ?? []) as ManagedDriver[];
}
