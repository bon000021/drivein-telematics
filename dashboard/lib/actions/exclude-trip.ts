"use server";

// Manager-side trip-exclusion actions. Sets / clears the
// excluded_at + excluded_by + exclusion_reason columns added in
// migration 011. Reversible — the manager can excludeTrip then
// unexcludeTrip if they change their mind.
//
// Different from the driver-request-approve flow (deletion-
// requests.ts) — that hard-deletes the trip and is initiated by
// the driver. Exclusion is initiated by the manager and is a soft,
// reversible state. Both surfaces coexist (hybrid model decided
// 2026-05-28).

import { revalidatePath } from "next/cache";

import { createSupabaseServerClient } from "@/lib/supabase/server";
import { loadViewer } from "@/lib/auth/viewer";
import { logAction } from "@/lib/audit";

type Result = { ok: true } | { ok: false; error: string };

async function loadTrip(
  supabase: Awaited<ReturnType<typeof createSupabaseServerClient>>,
  tripId: string,
) {
  const { data, error } = await supabase
    .from("trips")
    .select(
      "trip_id, driver_id, fleet_id, score, distance_km, excluded_at, excluded_by, exclusion_reason",
    )
    .eq("trip_id", tripId)
    .maybeSingle();
  if (error) throw error;
  return data;
}

// ── excludeTrip ────────────────────────────────────────────────────

export async function excludeTrip(input: {
  tripId: string;
  reason?: string;
}): Promise<Result> {
  const viewer = await loadViewer();
  if (!viewer) return { ok: false, error: "Not signed in." };

  const supabase = await createSupabaseServerClient();
  const trip = await loadTrip(supabase, input.tripId);
  if (!trip) return { ok: false, error: "Trip not found." };
  if (
    !viewer.isDriveInAdmin &&
    !viewer.fleets.some((f) => f.id === trip.fleet_id)
  ) {
    return { ok: false, error: "You don't have access to that fleet." };
  }
  if (trip.excluded_at) {
    return { ok: false, error: "Trip is already excluded." };
  }

  const reason = input.reason?.trim() || null;
  const { error: updErr } = await supabase
    .from("trips")
    .update({
      excluded_at: new Date().toISOString(),
      excluded_by: viewer.userId,
      exclusion_reason: reason,
    })
    .eq("trip_id", input.tripId);
  if (updErr) return { ok: false, error: updErr.message };

  await logAction(supabase, viewer, {
    fleetId: trip.fleet_id,
    action: "trip.exclude",
    targetType: "trip",
    targetId: input.tripId,
    metadata: {
      driver_id: trip.driver_id,
      reason,
      score_snapshot: trip.score,
      distance_km_snapshot: trip.distance_km,
    },
  });

  revalidatePath(`/drivers/${trip.driver_id}`);
  revalidatePath(`/drivers/${trip.driver_id}/trips/${input.tripId}`);
  revalidatePath("/");
  return { ok: true };
}

// ── unexcludeTrip ──────────────────────────────────────────────────

export async function unexcludeTrip(input: {
  tripId: string;
}): Promise<Result> {
  const viewer = await loadViewer();
  if (!viewer) return { ok: false, error: "Not signed in." };

  const supabase = await createSupabaseServerClient();
  const trip = await loadTrip(supabase, input.tripId);
  if (!trip) return { ok: false, error: "Trip not found." };
  if (
    !viewer.isDriveInAdmin &&
    !viewer.fleets.some((f) => f.id === trip.fleet_id)
  ) {
    return { ok: false, error: "You don't have access to that fleet." };
  }
  if (!trip.excluded_at) {
    return { ok: false, error: "Trip is not currently excluded." };
  }

  const { error: updErr } = await supabase
    .from("trips")
    .update({
      excluded_at: null,
      excluded_by: null,
      exclusion_reason: null,
    })
    .eq("trip_id", input.tripId);
  if (updErr) return { ok: false, error: updErr.message };

  await logAction(supabase, viewer, {
    fleetId: trip.fleet_id,
    action: "trip.unexclude",
    targetType: "trip",
    targetId: input.tripId,
    metadata: {
      driver_id: trip.driver_id,
      previous_reason: trip.exclusion_reason,
      previous_excluded_by: trip.excluded_by,
    },
  });

  revalidatePath(`/drivers/${trip.driver_id}`);
  revalidatePath(`/drivers/${trip.driver_id}/trips/${input.tripId}`);
  revalidatePath("/");
  return { ok: true };
}
