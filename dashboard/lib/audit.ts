// Audit log helper. Every state-changing server action calls this
// AFTER the mutation succeeds. Failure to log is treated as failure
// to act — `logAction` throws on insert error so callers handle it
// inside the same transaction-shape they use for the mutation.
//
// Schema + RLS: see supabase/migrations/005_fleet_activity_log.sql.
// The INSERT policy requires actor_user_id = auth.uid() AND fleet_id
// in the caller's fleet_users mapping, so a malicious manager can't
// forge actions against fleets they don't belong to.
//
// Usage:
//   await logAction(supabase, viewer, {
//     fleetId: driver.fleet_id,
//     action: 'driver.delete',
//     targetType: 'driver',
//     targetId: driver.id,
//     metadata: { name_snapshot: driver.name },
//   });

import type { SupabaseClient } from "@supabase/supabase-js";
import type { Viewer } from "@/lib/auth/viewer";

export type AuditEvent = {
  fleetId: string;
  action: string;          // dotted lowercase: 'driver.delete' etc.
  targetType?: string;     // 'driver' | 'trip' | 'csv_export' | ...
  targetId?: string;
  metadata?: Record<string, unknown>;
};

export async function logAction(
  supabase: SupabaseClient,
  viewer: Viewer,
  event: AuditEvent,
): Promise<void> {
  const { error } = await supabase.from("fleet_activity_log").insert({
    fleet_id: event.fleetId,
    actor_user_id: viewer.userId,
    actor_email: viewer.email,
    actor_kind: viewer.isDriveInAdmin ? "drivein_admin" : "fleet_manager",
    action: event.action,
    target_type: event.targetType ?? null,
    target_id: event.targetId ?? null,
    metadata: event.metadata ?? null,
  });
  if (error) {
    // Re-throw so the caller's server action surfaces the failure
    // to the user. We DON'T want a silent log miss — that would
    // defeat the audit-trail purpose.
    throw new Error(`audit log write failed: ${error.message}`);
  }
}
