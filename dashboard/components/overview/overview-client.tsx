"use client";

// Client wrapper around the three Overview UI sections.
// Subscribes to the SWR hook so the page auto-refreshes every 30s
// + on tab focus, while still using the server-rendered snapshot
// as the first paint.

import { useOverview } from "./use-overview";
import { KpiTiles } from "./kpi-tiles";
import { DriverTable } from "./driver-table";
import { RecentTrips } from "./recent-trips";
import { ExportButton } from "./export-button";
import type { OverviewData } from "@/lib/queries/overview";

export function OverviewClient({
  fleetId,
  initialData,
}: {
  fleetId: string;
  initialData: OverviewData;
}) {
  const { data, error } = useOverview(fleetId, initialData);
  // SWR with fallbackData guarantees `data` is set on first render.
  const live = data ?? initialData;

  return (
    <div className="p-6 md:p-8 space-y-6 max-w-7xl mx-auto">
      <header className="flex items-end justify-between gap-4 flex-wrap">
        <div>
          <h1 className="text-2xl font-semibold tracking-tight">Overview</h1>
          <p className="text-sm text-muted-foreground">
            Rolling 7-day view. Updates every 30s.
          </p>
        </div>
        <div className="flex items-center gap-3">
          {error && (
            <p className="text-xs text-destructive">
              Refresh failed — showing last good data.
            </p>
          )}
          <ExportButton fleetId={fleetId} />
        </div>
      </header>

      <KpiTiles kpis={live.kpis} />

      <div className="grid grid-cols-1 lg:grid-cols-[2fr_1fr] gap-6">
        <DriverTable drivers={live.drivers} />
        <RecentTrips trips={live.recentTrips} />
      </div>
    </div>
  );
}
