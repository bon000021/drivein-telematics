"use server";

// Server actions for the driver-initiated trip-deletion-request flow
// (migration 010). The driver creates the request from their phone
// (anon-key INSERT, RLS allows). The fleet manager resolves the
// request from the /requests page via the two actions below.
//
// Approving a request → hard delete on the trip (cascade kills
// events + the request row's FK to the trip — but we mark the
// request status first, so the row survives for audit).
//
// Rejecting → flip status to 'rejected', stamp resolved_by +
// resolved_at, trip stays untouched.
//
// Both actions audit-log under 'trip_deletion_request.*' namespaces.

import { revalidatePath } from "next/cache";

import { createSupabaseServerClient } from "@/lib/supabase/server";
import { loadViewer } from "@/lib/auth/viewer";
import { logAction } from "@/lib/audit";

type Result = { ok: true } | { ok: false; error: string };

async function loadRequest(
  supabase: Awaited<ReturnType<typeof createSupabaseServerClient>>,
  id: string,
) {
  const { data, error } = await supabase
    .from("trip_deletion_requests")
    .select(
      "id, trip_id, driver_id, fleet_id, status, recommendation, reason",
    )
    .eq("id", id)
    .maybeSingle();
  if (error) throw error;
  return data;
}

// ── approveDeletionRequest ────────────────────────────────────────

export async function approveDeletionRequest(input: {
  id: string;
}): Promise<Result> {
  const viewer = await loadViewer();
  if (!viewer) return { ok: false, error: "Not signed in." };

  const supabase = await createSupabaseServerClient();
  const req = await loadRequest(supabase, input.id);
  if (!req) return { ok: false, error: "Request not found." };
  if (req.status !== "pending") {
    return { ok: false, error: `Request is already ${req.status}.` };
  }
  if (
    !viewer.isDriveInAdmin &&
    !viewer.fleets.some((f) => f.id === req.fleet_id)
  ) {
    return { ok: false, error: "You don't have access to that fleet." };
  }

  // Flip the request first so it survives the cascade. Then hard-
  // delete the trip — the request's trip_id FK is `on delete
  // cascade` so it'd null the linkage, but we keep the snapshot
  // because we already wrote status + resolved_at.
  const nowIso = new Date().toISOString();
  const { error: updErr } = await supabase
    .from("trip_deletion_requests")
    .update({
      status: "approved",
      resolved_by: viewer.userId,
      resolved_at: nowIso,
    })
    .eq("id", input.id);
  if (updErr) return { ok: false, error: updErr.message };

  const { error: delErr } = await supabase
    .from("trips")
    .delete()
    .eq("trip_id", req.trip_id);
  if (delErr) return { ok: false, error: delErr.message };

  await logAction(supabase, viewer, {
    fleetId: req.fleet_id,
    action: "trip_deletion_request.approve",
    targetType: "trip",
    targetId: req.trip_id,
    metadata: {
      request_id: req.id,
      driver_id: req.driver_id,
      reason: req.reason,
      recommendation: req.recommendation,
    },
  });

  revalidatePath("/requests");
  revalidatePath(`/drivers/${req.driver_id}`);
  revalidatePath("/");
  return { ok: true };
}

// ── rejectDeletionRequest ─────────────────────────────────────────

export async function rejectDeletionRequest(input: {
  id: string;
  note?: string;
}): Promise<Result> {
  const viewer = await loadViewer();
  if (!viewer) return { ok: false, error: "Not signed in." };

  const supabase = await createSupabaseServerClient();
  const req = await loadRequest(supabase, input.id);
  if (!req) return { ok: false, error: "Request not found." };
  if (req.status !== "pending") {
    return { ok: false, error: `Request is already ${req.status}.` };
  }
  if (
    !viewer.isDriveInAdmin &&
    !viewer.fleets.some((f) => f.id === req.fleet_id)
  ) {
    return { ok: false, error: "You don't have access to that fleet." };
  }

  const { error: updErr } = await supabase
    .from("trip_deletion_requests")
    .update({
      status: "rejected",
      resolved_by: viewer.userId,
      resolved_at: new Date().toISOString(),
    })
    .eq("id", input.id);
  if (updErr) return { ok: false, error: updErr.message };

  await logAction(supabase, viewer, {
    fleetId: req.fleet_id,
    action: "trip_deletion_request.reject",
    targetType: "trip",
    targetId: req.trip_id,
    metadata: {
      request_id: req.id,
      driver_id: req.driver_id,
      reason: req.reason,
      recommendation: req.recommendation,
      reviewer_note: input.note ?? null,
    },
  });

  revalidatePath("/requests");
  revalidatePath(`/drivers/${req.driver_id}`);
  return { ok: true };
}
