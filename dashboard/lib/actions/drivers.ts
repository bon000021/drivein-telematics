"use server";

// Server actions for driver management. Every mutation:
//   1. Loads the viewer (auth gate).
//   2. Validates inputs (cheap defensive — RLS + FK + check
//      constraint do the load-bearing checks).
//   3. Performs the mutation through the cookie-bound server
//      Supabase client (RLS enforces fleet scoping).
//   4. Writes an audit row via logAction (throws on failure →
//      whole action fails → user sees the error).
//   5. revalidatePath('/drivers') so the list rebuilds.
//
// All return shapes are `{ ok: true } | { ok: false, error: string }`
// — client dialogs render the error string in a toast / inline.

import { revalidatePath } from "next/cache";

import { createSupabaseServerClient } from "@/lib/supabase/server";
import { loadViewer } from "@/lib/auth/viewer";
import { logAction } from "@/lib/audit";

const VEHICLE_CLASSES = [
  "car",
  "auto_rickshaw",
  "school_van",
  "bus",
] as const;
type VehicleClass = (typeof VEHICLE_CLASSES)[number];

type Result = { ok: true; id?: string } | { ok: false; error: string };

// ── helpers ───────────────────────────────────────────────────────

function validateClass(input: string): input is VehicleClass {
  return (VEHICLE_CLASSES as readonly string[]).includes(input);
}

function validateName(input: string): string | null {
  const trimmed = input.trim();
  if (trimmed.length === 0) return "Name is required.";
  if (trimmed.length > 80) return "Name is too long (max 80 chars).";
  return null;
}

function validatePhone(input: string | null): string | null {
  if (input === null || input.trim().length === 0) {
    return "Phone is required.";
  }
  const trimmed = input.trim();
  if (trimmed.length > 32) return "Phone is too long (max 32 chars).";

  // Format check — count digits only. International numbers per
  // E.164 are 8-15 digits including country code; Indian mobiles
  // are 10 digits without the country code. We accept anything in
  // the 10-15 range and store the user's original formatting so
  // a fleet manager who entered "+91 98765 43210" sees it back
  // exactly that way.
  //
  // Not enforced: actual carrier lookup (Twilio / NumVerify) or
  // SMS OTP verification. Defer until a customer asks (insurance
  // partner, regulatory). Format check catches typos like
  // name-in-phone-field, which is most of what we'd see today.
  const digits = trimmed.replace(/\D/g, "");
  if (digits.length < 10) {
    return "Phone needs at least 10 digits.";
  }
  if (digits.length > 15) {
    return "Phone has too many digits — check for typos.";
  }
  return null;
}

function validateEmail(input: string | null): string | null {
  if (input === null || input.trim().length === 0) return null; // optional
  const trimmed = input.trim();
  if (trimmed.length > 200) return "Email is too long (max 200 chars).";
  // Loose format check — anything with an @ and a dot somewhere
  // after it. Don't try to RFC-5322 here; the day this matters
  // we'll send a verification email and let bounces filter it.
  if (!/^[^\s@]+@[^\s@]+\.[^\s@]+$/.test(trimmed)) {
    return "Email doesn't look right.";
  }
  return null;
}

// ── createDriver ──────────────────────────────────────────────────

export async function createDriver(input: {
  fleetId: string;
  name: string;
  phone: string;
  email?: string;
  vehicleClass: string;
}): Promise<Result> {
  const viewer = await loadViewer();
  if (!viewer) return { ok: false, error: "Not signed in." };
  if (!viewer.fleets.some((f) => f.id === input.fleetId)) {
    return { ok: false, error: "You don't have access to that fleet." };
  }
  const nameErr = validateName(input.name);
  if (nameErr) return { ok: false, error: nameErr };
  const phoneErr = validatePhone(input.phone ?? null);
  if (phoneErr) return { ok: false, error: phoneErr };
  const emailErr = validateEmail(input.email ?? null);
  if (emailErr) return { ok: false, error: emailErr };
  if (!validateClass(input.vehicleClass)) {
    return { ok: false, error: "Invalid vehicle class." };
  }

  const supabase = await createSupabaseServerClient();
  const { data, error } = await supabase
    .from("drivers")
    .insert({
      fleet_id: input.fleetId,
      name: input.name.trim(),
      phone: input.phone.trim(),
      email: input.email?.trim() || null,
      vehicle_class: input.vehicleClass,
    })
    .select("id")
    .single();

  if (error) return { ok: false, error: error.message };

  await logAction(supabase, viewer, {
    fleetId: input.fleetId,
    action: "driver.create",
    targetType: "driver",
    targetId: data.id,
    metadata: {
      name: input.name.trim(),
      phone: input.phone.trim(),
      email: input.email?.trim() || null,
      vehicle_class: input.vehicleClass,
    },
  });

  revalidatePath("/drivers");
  revalidatePath("/");
  return { ok: true, id: data.id };
}

// ── updateDriver ──────────────────────────────────────────────────

export async function updateDriver(input: {
  id: string;
  name: string;
  phone: string;
  email?: string;
  vehicleClass: string;
}): Promise<Result> {
  const viewer = await loadViewer();
  if (!viewer) return { ok: false, error: "Not signed in." };

  const nameErr = validateName(input.name);
  if (nameErr) return { ok: false, error: nameErr };
  const phoneErr = validatePhone(input.phone ?? null);
  if (phoneErr) return { ok: false, error: phoneErr };
  const emailErr = validateEmail(input.email ?? null);
  if (emailErr) return { ok: false, error: emailErr };
  if (!validateClass(input.vehicleClass)) {
    return { ok: false, error: "Invalid vehicle class." };
  }

  const supabase = await createSupabaseServerClient();

  // Pre-read for audit "before" snapshot + fleet scoping check.
  // RLS already prevents reading a driver outside the viewer's
  // fleets, so a null result = not found OR not permitted.
  const { data: existing, error: readErr } = await supabase
    .from("drivers")
    .select("id, fleet_id, name, phone, email, vehicle_class")
    .eq("id", input.id)
    .maybeSingle();
  if (readErr) return { ok: false, error: readErr.message };
  if (!existing) return { ok: false, error: "Driver not found." };
  if (!viewer.fleets.some((f) => f.id === existing.fleet_id)) {
    return { ok: false, error: "You don't have access to that fleet." };
  }

  const { error: updErr } = await supabase
    .from("drivers")
    .update({
      name: input.name.trim(),
      phone: input.phone.trim(),
      email: input.email?.trim() || null,
      vehicle_class: input.vehicleClass,
    })
    .eq("id", input.id);
  if (updErr) return { ok: false, error: updErr.message };

  await logAction(supabase, viewer, {
    fleetId: existing.fleet_id,
    action: "driver.update",
    targetType: "driver",
    targetId: input.id,
    metadata: {
      before: {
        name: existing.name,
        phone: existing.phone,
        email: existing.email,
        vehicle_class: existing.vehicle_class,
      },
      after: {
        name: input.name.trim(),
        phone: input.phone.trim(),
        email: input.email?.trim() || null,
        vehicle_class: input.vehicleClass,
      },
    },
  });

  revalidatePath("/drivers");
  revalidatePath(`/drivers/${input.id}`);
  revalidatePath("/");
  return { ok: true, id: input.id };
}

// ── approveDriver ─────────────────────────────────────────────────
//
// Flips a phone-self-registered driver (approval_status = 'pending',
// migration 016) to 'approved'. Rejecting a pending driver is just
// the existing deleteDriver (soft-deactivate) — no separate verb.

export async function approveDriver(input: { id: string }): Promise<Result> {
  const viewer = await loadViewer();
  if (!viewer) return { ok: false, error: "Not signed in." };

  const supabase = await createSupabaseServerClient();
  const { data: existing, error: readErr } = await supabase
    .from("drivers")
    .select("id, fleet_id, name, phone, approval_status, deleted_at")
    .eq("id", input.id)
    .maybeSingle();
  if (readErr) return { ok: false, error: readErr.message };
  if (!existing) return { ok: false, error: "Driver not found." };
  if (!viewer.fleets.some((f) => f.id === existing.fleet_id)) {
    return { ok: false, error: "You don't have access to that fleet." };
  }
  if (existing.deleted_at !== null) {
    return { ok: false, error: "Driver is deactivated." };
  }
  if (existing.approval_status === "approved") {
    return { ok: false, error: "Driver is already approved." };
  }

  const { error: updErr } = await supabase
    .from("drivers")
    .update({ approval_status: "approved" })
    .eq("id", input.id);
  if (updErr) return { ok: false, error: updErr.message };

  await logAction(supabase, viewer, {
    fleetId: existing.fleet_id,
    action: "driver.approve",
    targetType: "driver",
    targetId: input.id,
    metadata: {
      name_snapshot: existing.name,
      phone_snapshot: existing.phone,
    },
  });

  revalidatePath("/drivers");
  revalidatePath(`/drivers/${input.id}`);
  revalidatePath("/");
  return { ok: true, id: input.id };
}

// ── deleteDriver — soft-delete ───────────────────────────────────
//
// Sets deleted_at = now() rather than hard-deleting the row. Trip
// history stays intact (the on-delete-cascade FK from trips would
// nuke it on a hard delete; we avoid that here by issuing an
// UPDATE instead of a DELETE). Audit action is `driver.deactivate`
// — the function name stays `deleteDriver` because that's what the
// UI calls it, but the wire-level action is more precise.
//
// Re-activation isn't supported from the dashboard yet — fleet
// manager would have to ask support. Easy follow-up: a separate
// `reactivateDriver` action that sets deleted_at = null.

export async function deleteDriver(input: { id: string }): Promise<Result> {
  const viewer = await loadViewer();
  if (!viewer) return { ok: false, error: "Not signed in." };

  const supabase = await createSupabaseServerClient();

  const { data: existing, error: readErr } = await supabase
    .from("drivers")
    .select("id, fleet_id, name, phone, email, vehicle_class, deleted_at")
    .eq("id", input.id)
    .maybeSingle();
  if (readErr) return { ok: false, error: readErr.message };
  if (!existing) return { ok: false, error: "Driver not found." };
  if (!viewer.fleets.some((f) => f.id === existing.fleet_id)) {
    return { ok: false, error: "You don't have access to that fleet." };
  }
  if (existing.deleted_at !== null) {
    return { ok: false, error: "Driver is already deactivated." };
  }

  // Trip count is captured for the audit log so a reviewer can see
  // how much history was effectively retired (still in the DB,
  // just no longer visible in active lists).
  const { count: tripCountSnapshot } = await supabase
    .from("trips")
    .select("trip_id", { count: "exact", head: true })
    .eq("driver_id", input.id);

  const { error: updErr } = await supabase
    .from("drivers")
    .update({ deleted_at: new Date().toISOString() })
    .eq("id", input.id);
  if (updErr) return { ok: false, error: updErr.message };

  await logAction(supabase, viewer, {
    fleetId: existing.fleet_id,
    action: "driver.deactivate",
    targetType: "driver",
    targetId: input.id,
    metadata: {
      name_snapshot: existing.name,
      phone_snapshot: existing.phone,
      email_snapshot: existing.email,
      vehicle_class_snapshot: existing.vehicle_class,
      trip_count_snapshot: tripCountSnapshot ?? 0,
    },
  });

  revalidatePath("/drivers");
  revalidatePath(`/drivers/${input.id}`);
  revalidatePath("/");
  return { ok: true, id: input.id };
}
