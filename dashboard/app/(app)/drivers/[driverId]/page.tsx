// Per-driver detail page.
//
// Layout:
//   ┌───────────────────────────────────────────┐
//   │  ← Back     Ravi  •  Auto-rickshaw       │
//   │  78 avg over 14 trips · last 7 days        │
//   ├──────────────────────────┬────────────────┤
//   │  Score trajectory chart  │  Insights      │
//   │                          │                │
//   ├──────────────────────────┤  Top events    │
//   │  Trips list              │  (map)         │
//   └──────────────────────────┴────────────────┘
//
// Server component — fetches data + analytics, hands to UI. No
// client-side SWR here; per-driver data changes slowly and the
// dashboard auto-refreshes on nav anyway.

import Link from "next/link";
import { ArrowLeft } from "lucide-react";
import { notFound } from "next/navigation";

import { createSupabaseServerClient } from "@/lib/supabase/server";
import { loadDriverDetail } from "@/lib/queries/driver-detail";
import { loadExcludedTripsForDriver } from "@/lib/queries/excluded-trips";
import {
  computeScoreSummary,
  summarizeForDriver,
} from "@/lib/intelligence/trends";
import { ScoreChart } from "@/components/driver-detail/score-chart";
import { InsightsPanel } from "@/components/driver-detail/insights-panel";
import { DriverTripsList } from "@/components/driver-detail/driver-trips-list";
import { ExcludedTripsSection } from "@/components/driver-detail/excluded-trips-section";
import { fmtScore, scoreTextClass } from "@/lib/scoring";
import { cn } from "@/lib/utils";

export default async function DriverDetailPage({
  params,
}: {
  params: Promise<{ driverId: string }>;
}) {
  const { driverId } = await params;
  const supabase = await createSupabaseServerClient();
  const [data, excludedTrips] = await Promise.all([
    loadDriverDetail(supabase, driverId),
    loadExcludedTripsForDriver(supabase, driverId),
  ]);

  if (!data) {
    // Either the driver doesn't exist or RLS hid them from this
    // viewer. Both look the same to the user — 404 is right.
    notFound();
  }

  const { driver, trips, tripSummaries } = data;
  const summary = computeScoreSummary(tripSummaries);
  const insights = summarizeForDriver(tripSummaries);

  return (
    <div className="p-6 md:p-8 space-y-6 max-w-7xl mx-auto">
      {/* ── Header ──────────────────────────────────────────────── */}
      <header className="space-y-1">
        <Link
          href="/"
          className="inline-flex items-center gap-1 text-xs text-muted-foreground hover:text-foreground transition-colors"
        >
          <ArrowLeft className="h-3 w-3" />
          Back to overview
        </Link>
        <div className="flex items-end gap-4">
          <h1 className="text-2xl font-semibold tracking-tight">
            {driver.name}
          </h1>
          <span className="text-sm text-muted-foreground pb-1">
            {fmtVehicleClass(driver.vehicle_class)}
          </span>
        </div>
        <p className="text-sm text-muted-foreground">
          {trips.length === 0 ? (
            "No trips in the last 30 days."
          ) : (
            <>
              <span className={cn("font-medium", scoreTextClass(summary.mean))}>
                {fmtScore(summary.mean)} avg
              </span>{" "}
              over {summary.count} trip{summary.count === 1 ? "" : "s"} · last 30 days
            </>
          )}
        </p>
      </header>

      {/* Deactivation banner — driver was soft-deleted but trip
          history is still here. Shown above the chart so it's
          unmissable. */}
      {driver.deleted_at && (
        <div
          className="rounded-md border border-border bg-muted/50 px-4 py-3 text-sm"
          role="status"
        >
          <span className="font-medium">Deactivated</span>{" "}
          <span className="text-muted-foreground">
            on {new Date(driver.deleted_at).toLocaleDateString(undefined, {
              day: "2-digit",
              month: "short",
              year: "numeric",
            })}
            . Trip history is preserved. Contact DriveIn to re-activate.
          </span>
        </div>
      )}

      {/* ── Main grid ───────────────────────────────────────────── */}
      {/* Two columns on wide screens — chart + trips on the left,
          insights panel on the right. Stacked on narrow. Previously
          had a "top harsh-event locations" mini-map under the
          insights, removed 2026-05-27: 3 random pins on a city map
          didn't tell a story (the per-trip map shows the same data
          in context with the route polyline). */}
      <div className="grid grid-cols-1 lg:grid-cols-[2fr_1fr] gap-6">
        <div className="space-y-6">
          <ScoreChart trips={trips} />
          <DriverTripsList trips={trips} driverId={driver.id} />
          <ExcludedTripsSection
            trips={excludedTrips}
            driverId={driver.id}
          />
        </div>
        <div className="space-y-6">
          <InsightsPanel insights={insights} />
        </div>
      </div>
    </div>
  );
}

function fmtVehicleClass(cls: string | null | undefined): string {
  switch (cls) {
    case "car": return "Car";
    case "auto_rickshaw": return "Auto-rickshaw";
    case "school_van": return "School van";
    case "bus": return "Bus";
    default: return cls ?? "—";
  }
}
