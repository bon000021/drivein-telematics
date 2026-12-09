// Per-fleet admin drill-down — see any fleet's Overview "as if
// you were that fleet's manager". Reuses the existing OverviewClient
// from the fleet overview, since the admin RLS bypass policies (migration 009) make
// the same data queries return the requested fleet's rows.
//
// The header makes clear this is the admin view (no risk of
// confusion with the manager's own fleet) and links back to
// /admin.

import Link from "next/link";
import { notFound } from "next/navigation";
import { ArrowLeft, Shield } from "lucide-react";

import { createSupabaseServerClient } from "@/lib/supabase/server";
import { loadViewer } from "@/lib/auth/viewer";
import { loadOverview } from "@/lib/queries/overview";
import { OverviewClient } from "@/components/overview/overview-client";

export default async function AdminFleetDrilldownPage({
  params,
}: {
  params: Promise<{ fleetId: string }>;
}) {
  const viewer = await loadViewer();
  if (!viewer?.isDriveInAdmin) notFound();

  const { fleetId } = await params;
  const supabase = await createSupabaseServerClient();

  // Resolve fleet name for the header. RLS bypass on `fleets`
  // means admin can read any fleet row.
  const { data: fleet, error: fleetErr } = await supabase
    .from("fleets")
    .select("id, name")
    .eq("id", fleetId)
    .maybeSingle();
  if (fleetErr) throw fleetErr;
  if (!fleet) notFound();

  const initialData = await loadOverview(supabase, fleetId);

  return (
    <div className="space-y-0">
      {/* Admin context banner — distinct from a fleet manager's
          own view so we don't mistake it for our own data. Sits
          above the reused OverviewClient (which has its own
          header inside). */}
      <div className="border-b border-border bg-muted/30 px-6 md:px-8 py-3">
        <div className="max-w-7xl mx-auto flex items-center justify-between gap-4">
          <Link
            href="/admin"
            className="inline-flex items-center gap-1 text-xs text-muted-foreground hover:text-foreground transition-colors"
          >
            <ArrowLeft className="h-3 w-3" />
            All fleets
          </Link>
          <div className="flex items-center gap-2 text-xs">
            <Shield className="h-3.5 w-3.5 text-primary" />
            <span className="text-muted-foreground">
              Admin view of <span className="font-medium text-foreground">{fleet.name}</span>
            </span>
          </div>
        </div>
      </div>

      <OverviewClient fleetId={fleetId} initialData={initialData} />
    </div>
  );
}
