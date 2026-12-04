// Overview page — server component.
//
// Fetches the initial Overview snapshot from Supabase server-side
// so the first paint already has data (no loading skeleton on
// every nav). Hands off to OverviewClient which subscribes to
// SWR for the rolling 30s refetch + tab-focus revalidation.
//
// Fleet scoping: a viewer can be in multiple fleets. For M2 we
// scope to the first one (typical pilot case: one fleet per
// manager). Fleet-switching UI lands in M6 admin work.
//
// Admin-only viewer with no fleet membership → we render a "pick a
// fleet" hint pointing at the future admin overview. They can
// still see /admin once that page is built (M6).

import { createSupabaseServerClient } from "@/lib/supabase/server";
import { loadOverview } from "@/lib/queries/overview";
import { loadActiveTrips } from "@/lib/queries/active-trips";
import { loadViewer } from "@/lib/auth/viewer";
import { OverviewClient } from "@/components/overview/overview-client";
import { ActiveTripsBanner } from "@/components/active-trips-banner";

export default async function OverviewPage() {
  const viewer = await loadViewer();
  // Layout has already verified viewer exists + has fleet OR
  // is admin. Belt-and-suspenders narrow for TS.
  if (!viewer) return null;

  if (viewer.fleets.length === 0) {
    // Admin with no fleet membership. M6 will land a real
    // cross-fleet overview here; for now point them at /admin
    // and the SQL editor.
    return (
      <div className="p-8 max-w-2xl space-y-2">
        <h1 className="text-2xl font-semibold">Overview</h1>
        <p className="text-muted-foreground text-sm">
          You&apos;re a DriveIn admin with no fleet membership. The
          cross-fleet overview lands in Milestone 6 — until then,
          query Supabase directly or add yourself to a fleet via
          <code className="ml-1 px-1 py-0.5 rounded bg-muted">
            insert into fleet_users
          </code>
          .
        </p>
      </div>
    );
  }

  const fleetId = viewer.fleets[0].id;
  const supabase = await createSupabaseServerClient();
  const [initialData, activeTrips] = await Promise.all([
    loadOverview(supabase, fleetId),
    loadActiveTrips(supabase, { fleetId }),
  ]);

  return (
    <div className="space-y-4">
      {activeTrips.length > 0 && (
        <div className="px-6 md:px-8 pt-6">
          <ActiveTripsBanner initial={activeTrips} showFleet={false} />
        </div>
      )}
      <OverviewClient fleetId={fleetId} initialData={initialData} />
    </div>
  );
}
