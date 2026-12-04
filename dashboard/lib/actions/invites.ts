"use server";

// Server actions for driver invites (migration 018). Same contract
// as lib/actions/drivers.ts: viewer gate → validate → mutate through
// the cookie-bound client → audit → revalidate. Creation and the
// require-invite toggle go through SECURITY DEFINER RPCs (the RPC
// re-checks fleet membership server-side); revocation is a plain
// RLS-scoped delete.

import { revalidatePath } from "next/cache";

import { createSupabaseServerClient } from "@/lib/supabase/server";
import { loadViewer } from "@/lib/auth/viewer";
import { logAction } from "@/lib/audit";

type CreateResult =
  | { ok: true; inviteId: string; code: string; expiresAt: string }
  | { ok: false; error: string };

type Result = { ok: true } | { ok: false; error: string };

// ── createInvite ──────────────────────────────────────────────────
//
// Returns the PLAINTEXT code exactly once — only its hash is stored,
// so the dialog must show it immediately and the manager passes it
// to the driver themselves (in person / WhatsApp).

export async function createInvite(input: {
  fleetId: string;
  name: string;
  phone: string;
}): Promise<CreateResult> {
  const viewer = await loadViewer();
  if (!viewer) return { ok: false, error: "Not signed in." };
  if (!viewer.fleets.some((f) => f.id === input.fleetId)) {
    return { ok: false, error: "You don't have access to that fleet." };
  }
  const name = input.name.trim();
  if (name.length === 0) return { ok: false, error: "Name is required." };
  if (name.length > 80) {
    return { ok: false, error: "Name is too long (max 80 chars)." };
  }
  const phone = input.phone.trim();
  const digits = phone.replace(/\D/g, "");
  if (digits.length < 10) {
    return { ok: false, error: "Phone needs at least 10 digits." };
  }
  if (digits.length > 15) {
    return { ok: false, error: "Phone has too many digits — check for typos." };
  }

  const supabase = await createSupabaseServerClient();
  const { data, error } = await supabase.rpc("create_driver_invite", {
    p_fleet_id: input.fleetId,
    p_name: name,
    p_phone: phone,
    p_vehicle_class: "car", // pilot: fixed, mirrors DriverFormDialog
  });
  if (error) return { ok: false, error: error.message };
  const row = Array.isArray(data) ? data[0] : data;
  if (!row?.code) return { ok: false, error: "Unexpected backend response." };

  await logAction(supabase, viewer, {
    fleetId: input.fleetId,
    action: "invite.create",
    targetType: "invite",
    targetId: row.invite_id,
    // The code itself is deliberately NOT logged — the audit trail
    // records that an invite exists for this person, not the secret.
    metadata: { name, phone, expires_at: row.expires_at },
  });

  revalidatePath("/drivers");
  return {
    ok: true,
    inviteId: row.invite_id,
    code: row.code,
    expiresAt: row.expires_at,
  };
}

// ── revokeInvite ──────────────────────────────────────────────────

export async function revokeInvite(input: { id: string }): Promise<Result> {
  const viewer = await loadViewer();
  if (!viewer) return { ok: false, error: "Not signed in." };

  const supabase = await createSupabaseServerClient();
  // Pre-read for the audit snapshot + fleet scoping (RLS hides
  // invites outside the viewer's fleets, so null = gone or not ours).
  const { data: existing, error: readErr } = await supabase
    .from("driver_invites")
    .select("id, fleet_id, name, phone, claimed_at")
    .eq("id", input.id)
    .maybeSingle();
  if (readErr) return { ok: false, error: readErr.message };
  if (!existing) return { ok: false, error: "Invite not found." };
  if (!viewer.fleets.some((f) => f.id === existing.fleet_id)) {
    return { ok: false, error: "You don't have access to that fleet." };
  }
  if (existing.claimed_at !== null) {
    return { ok: false, error: "Invite was already claimed." };
  }

  const { error: delErr } = await supabase
    .from("driver_invites")
    .delete()
    .eq("id", input.id);
  if (delErr) return { ok: false, error: delErr.message };

  await logAction(supabase, viewer, {
    fleetId: existing.fleet_id,
    action: "invite.revoke",
    targetType: "invite",
    targetId: input.id,
    metadata: { name_snapshot: existing.name, phone_snapshot: existing.phone },
  });

  revalidatePath("/drivers");
  return { ok: true };
}

// ── setRequireInvite ──────────────────────────────────────────────

export async function setRequireInvite(input: {
  fleetId: string;
  value: boolean;
}): Promise<Result> {
  const viewer = await loadViewer();
  if (!viewer) return { ok: false, error: "Not signed in." };
  if (!viewer.fleets.some((f) => f.id === input.fleetId)) {
    return { ok: false, error: "You don't have access to that fleet." };
  }

  const supabase = await createSupabaseServerClient();
  const { error } = await supabase.rpc("set_fleet_require_invite", {
    p_fleet_id: input.fleetId,
    p_value: input.value,
  });
  if (error) return { ok: false, error: error.message };

  await logAction(supabase, viewer, {
    fleetId: input.fleetId,
    action: "fleet.require_invite",
    targetType: "fleet",
    targetId: input.fleetId,
    metadata: { value: input.value },
  });

  revalidatePath("/drivers");
  return { ok: true };
}
