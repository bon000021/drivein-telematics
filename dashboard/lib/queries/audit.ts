// Admin-only audit log query — reads fleet_activity_log across
// every fleet. RLS scopes to drivein_admins; non-admins get zero
// rows even if they reach this code.
//
// Returns rows newest-first with the embedded fleet name so the
// UI can display human-readable context without a join in JSX.

import type { SupabaseClient } from "@supabase/supabase-js";

export type AuditLogRow = {
  id: string;
  fleet_id: string;
  fleet_name: string;
  actor_email: string;
  actor_kind: "fleet_manager" | "drivein_admin";
  action: string;
  target_type: string | null;
  target_id: string | null;
  metadata: Record<string, unknown> | null;
  created_at: string;
};

export async function loadRecentAuditLog(
  supabase: SupabaseClient,
  opts: { limit?: number; fleetId?: string } = {},
): Promise<AuditLogRow[]> {
  const limit = opts.limit ?? 100;

  let query = supabase
    .from("fleet_activity_log")
    .select(
      "id, fleet_id, actor_email, actor_kind, action, target_type, target_id, metadata, created_at, fleets(name)",
    )
    .order("created_at", { ascending: false })
    .limit(limit);

  if (opts.fleetId) query = query.eq("fleet_id", opts.fleetId);

  const { data, error } = await query;
  if (error) throw error;

  return ((data ?? []) as Array<{
    id: string;
    fleet_id: string;
    actor_email: string;
    actor_kind: "fleet_manager" | "drivein_admin";
    action: string;
    target_type: string | null;
    target_id: string | null;
    metadata: Record<string, unknown> | null;
    created_at: string;
    fleets: { name: string } | { name: string }[] | null;
  }>).map((r) => {
    const fleetEmbed = Array.isArray(r.fleets) ? r.fleets[0] : r.fleets;
    return {
      id: r.id,
      fleet_id: r.fleet_id,
      fleet_name: fleetEmbed?.name ?? "(deleted fleet)",
      actor_email: r.actor_email,
      actor_kind: r.actor_kind,
      action: r.action,
      target_type: r.target_type,
      target_id: r.target_id,
      metadata: r.metadata,
      created_at: r.created_at,
    };
  });
}
