// Driver-invite queries (migration 018). Only OPEN invites are
// listed — claimed ones become drivers and show up in the driver
// list instead; expired ones are shown so the manager understands
// why a code stopped working and can revoke + reissue.

import type { SupabaseClient } from "@supabase/supabase-js";

export type DriverInvite = {
  id: string;
  fleet_id: string;
  name: string;
  phone: string | null;
  vehicle_class: string;
  created_at: string;
  expires_at: string;
};

/// Postgres "this schema object doesn't exist" codes — surfaced when
/// the dashboard deploys ahead of migration 018. The Drivers page must
/// keep working (drivers list, approvals) with invites degraded to
/// their defaults, not 500 on load.
const MIGRATION_LAG_CODES = new Set([
  "42P01", // undefined_table  (driver_invites missing)
  "42703", // undefined_column (fleets.require_invite missing)
]);

/// Open (unclaimed) invites for a fleet, newest first. The code
/// itself is NOT retrievable — only its hash is stored; the plaintext
/// was shown once at creation. Returns [] until migration 018 runs.
export async function loadOpenInvitesForFleet(
  supabase: SupabaseClient,
  fleetId: string,
): Promise<DriverInvite[]> {
  const { data, error } = await supabase
    .from("driver_invites")
    .select("id, fleet_id, name, phone, vehicle_class, created_at, expires_at")
    .eq("fleet_id", fleetId)
    .is("claimed_at", null)
    .order("created_at", { ascending: false });

  if (error) {
    if (MIGRATION_LAG_CODES.has(error.code)) return [];
    throw error;
  }
  return (data ?? []) as DriverInvite[];
}

/// The fleet's require_invite flag (migration 018). Drives both the
/// toggle state and the explanatory copy on the Drivers page.
/// Returns false until migration 018 runs.
export async function loadRequireInvite(
  supabase: SupabaseClient,
  fleetId: string,
): Promise<boolean> {
  const { data, error } = await supabase
    .from("fleets")
    .select("require_invite")
    .eq("id", fleetId)
    .maybeSingle();

  if (error) {
    if (MIGRATION_LAG_CODES.has(error.code)) return false;
    throw error;
  }
  return (data?.require_invite as boolean | undefined) ?? false;
}
