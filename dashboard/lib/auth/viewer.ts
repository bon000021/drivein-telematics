// Server-side helper that loads everything a protected page needs
// to know about the current user in one call:
//
//   - their auth user record (id, email)
//   - the fleet rows they're mapped to via fleet_users
//   - whether they're a DriveIn admin (drivein_admins membership)
//
// Cached per request via React's `cache` so a layout + multiple
// pages can call it without firing redundant Supabase queries.
//
// Returns `null` if the user isn't authenticated — middleware should
// have already redirected, but we double-check defensively. Pages
// that get a null here can render a sign-in CTA.

import { cache } from "react";
import { createSupabaseServerClient } from "@/lib/supabase/server";

export type ViewerFleet = {
  id: string;
  name: string;
  role: string;
};

export type Viewer = {
  userId: string;
  email: string;
  fleets: ViewerFleet[];
  isDriveInAdmin: boolean;
};

/// Returns the viewer record or `null` if unauthenticated. Wrapped in
/// React's `cache` so calling it from layout + pages in the same
/// render only hits the database once.
export const loadViewer = cache(async (): Promise<Viewer | null> => {
  const supabase = await createSupabaseServerClient();
  const { data: userData, error: userErr } = await supabase.auth.getUser();
  if (userErr || !userData.user) return null;

  const userId = userData.user.id;
  const email = userData.user.email ?? "";

  // Fleet memberships + the fleet's display name. RLS lets the user
  // read their own fleet_users rows AND the fleets they map to. A
  // viewer mapped to zero fleets is the "lockout" case.
  const { data: memberships } = await supabase
    .from("fleet_users")
    .select("fleet_id, role, fleets(name)")
    .eq("user_id", userId);

  const fleets: ViewerFleet[] = (memberships ?? []).map((m) => {
    // Supabase's nested select returns the related row as an object
    // (or null) on a `to-one` FK. Defensively narrow the type since
    // PostgREST sometimes gives an array shape.
    const fleetObj = Array.isArray(m.fleets) ? m.fleets[0] : m.fleets;
    return {
      id: m.fleet_id as string,
      name: (fleetObj?.name as string | undefined) ?? "(unnamed fleet)",
      role: (m.role as string | undefined) ?? "manager",
    };
  });

  // DriveIn admin check. drivein_admins is a tiny table — one row
  // per developer/staff with access to cross-fleet views. RLS allows
  // any authenticated user to read their own row (and only their own
  // row), so a no-op return = not an admin.
  const { data: adminRows } = await supabase
    .from("drivein_admins")
    .select("user_id")
    .eq("user_id", userId)
    .limit(1);

  return {
    userId,
    email,
    fleets,
    isDriveInAdmin: (adminRows?.length ?? 0) > 0,
  };
});
