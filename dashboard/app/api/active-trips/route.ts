// GET /api/active-trips
//
// JSON list of in-progress trips for the viewer. RLS scopes the rows
// to fleets the viewer belongs to (admins see all). Used by the
// ActiveTripsBanner client component for its 30-second polling.
//
// Route handler not server action because the banner re-fetches via
// `fetch()` on a timer — server actions are for mutations / RSC.

import { NextResponse } from "next/server";

import { createSupabaseServerClient } from "@/lib/supabase/server";
import { loadViewer } from "@/lib/auth/viewer";
import { loadActiveTrips } from "@/lib/queries/active-trips";

export async function GET() {
  const viewer = await loadViewer();
  if (!viewer) {
    return NextResponse.json({ error: "not signed in" }, { status: 401 });
  }
  const supabase = await createSupabaseServerClient();
  try {
    const rows = await loadActiveTrips(supabase);
    return NextResponse.json(rows, {
      headers: { "Cache-Control": "no-store" },
    });
  } catch (e) {
    const msg = e instanceof Error ? e.message : String(e);
    return NextResponse.json({ error: msg }, { status: 500 });
  }
}
