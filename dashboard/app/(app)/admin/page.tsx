// DriveIn admin home — cross-fleet overview. One row per fleet
// with the KPIs a support person would want: driver count, trip
// volume (7d + total), avg score (7d), last activity. Clicking
// a fleet drills into the per-fleet view (B2 — coming next).
//
// Gated server-side: non-admin viewers get notFound() so the URL
// can't be probed.

import Link from "next/link";
import { notFound } from "next/navigation";
import { ChevronRight } from "lucide-react";

import { createSupabaseServerClient } from "@/lib/supabase/server";
import { loadViewer } from "@/lib/auth/viewer";
import { loadAdminFleetList } from "@/lib/queries/admin";
import { loadActiveTrips } from "@/lib/queries/active-trips";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table";
import { ActiveTripsBanner } from "@/components/active-trips-banner";
import { fmtScore, scoreTextClass } from "@/lib/scoring";
import { cn } from "@/lib/utils";

export default async function AdminHomePage() {
  const viewer = await loadViewer();
  if (!viewer?.isDriveInAdmin) notFound();

  const supabase = await createSupabaseServerClient();
  const [fleets, activeTrips] = await Promise.all([
    loadAdminFleetList(supabase),
    loadActiveTrips(supabase),
  ]);

  // Cross-fleet totals for the strip at the top.
  const totalFleets = fleets.length;
  const totalDrivers = fleets.reduce((a, f) => a + f.driver_count, 0);
  const totalTripsThisWeek = fleets.reduce((a, f) => a + f.trips_7d, 0);

  return (
    <div className="p-6 md:p-8 space-y-6 max-w-7xl mx-auto">
      <header className="space-y-1">
        <p className="text-xs uppercase tracking-wide text-muted-foreground">
          DriveIn admin
        </p>
        <h1 className="text-2xl font-semibold tracking-tight">All fleets</h1>
        <p className="text-sm text-muted-foreground">
          {totalFleets} fleet{totalFleets === 1 ? "" : "s"} ·{" "}
          {totalDrivers} active driver{totalDrivers === 1 ? "" : "s"} ·{" "}
          {totalTripsThisWeek} trip{totalTripsThisWeek === 1 ? "" : "s"} this week
        </p>
      </header>

      <ActiveTripsBanner initial={activeTrips} showFleet={true} />


      {fleets.length === 0 ? (
        <div className="rounded-md border border-border bg-card p-12 text-center text-sm text-muted-foreground">
          No fleets in the system yet. Create one via the SQL editor:
          <pre className="mt-4 text-left inline-block text-xs">
            insert into fleets (name) values (&apos;Fleet Name&apos;);
          </pre>
        </div>
      ) : (
        <div className="rounded-md border border-border bg-card">
          <Table>
            <TableHeader>
              <TableRow>
                <TableHead>Fleet</TableHead>
                <TableHead>Join code</TableHead>
                <TableHead className="text-right">Drivers</TableHead>
                <TableHead className="text-right">Trips (7d)</TableHead>
                <TableHead className="text-right">Trips (all)</TableHead>
                <TableHead className="text-right">Avg score (7d)</TableHead>
                <TableHead className="text-right">Last activity</TableHead>
                <TableHead className="w-[1%]" />
              </TableRow>
            </TableHeader>
            <TableBody>
              {fleets.map((f) => (
                <TableRow
                  key={f.fleet_id}
                  className="cursor-pointer hover:bg-accent/40"
                >
                  <TableCell>
                    <Link
                      href={`/admin/fleets/${f.fleet_id}`}
                      className="block py-1 -my-1"
                    >
                      <div className="font-medium">{f.fleet_name}</div>
                      <div className="text-xs text-muted-foreground">
                        added {fmtDate(f.created_at)}
                      </div>
                    </Link>
                  </TableCell>
                  <TableCell>
                    {f.join_code ? (
                      <code className="px-1.5 py-0.5 rounded bg-muted text-xs font-mono tracking-widest">
                        {f.join_code}
                      </code>
                    ) : (
                      <span className="text-xs text-muted-foreground">—</span>
                    )}
                  </TableCell>
                  <TableCell className="text-right tabular-nums">
                    {f.driver_count}
                  </TableCell>
                  <TableCell className="text-right tabular-nums">
                    {f.trips_7d}
                  </TableCell>
                  <TableCell className="text-right tabular-nums">
                    {f.trips_total}
                  </TableCell>
                  <TableCell
                    className={cn(
                      "text-right tabular-nums font-medium",
                      scoreTextClass(f.avg_score_7d),
                    )}
                  >
                    {fmtScore(f.avg_score_7d)}
                  </TableCell>
                  <TableCell className="text-right text-muted-foreground tabular-nums">
                    {fmtRelative(f.last_trip_at)}
                  </TableCell>
                  <TableCell className="text-right">
                    <ChevronRight className="h-4 w-4 text-muted-foreground" />
                  </TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        </div>
      )}
    </div>
  );
}

function fmtDate(iso: string | null): string {
  if (!iso) return "—";
  return new Date(iso).toLocaleDateString(undefined, {
    day: "2-digit",
    month: "short",
    year: "numeric",
  });
}

function fmtRelative(iso: string | null): string {
  if (!iso) return "Never";
  const ms = Date.now() - new Date(iso).getTime();
  if (Number.isNaN(ms) || ms < 0) return "—";
  const min = Math.floor(ms / 60000);
  if (min < 60) return `${min}m ago`;
  const hr = Math.floor(min / 60);
  if (hr < 24) return `${hr}h ago`;
  const day = Math.floor(hr / 24);
  if (day === 1) return "yesterday";
  if (day < 7) return `${day}d ago`;
  return new Date(iso).toLocaleDateString(undefined, {
    day: "2-digit",
    month: "short",
  });
}
