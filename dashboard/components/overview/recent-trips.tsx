// Right-side panel on the Overview page replacing the cut live
// fleet map (per the M2 planning conversation). Shows the 5 most
// recent trips across the fleet with driver name + score + when.
//
// Click → /drivers/[id]/trips/[trip_id] which renders the M4
// per-trip detail page once that ships.

import Link from "next/link";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import type { OverviewRecentTrip } from "@/lib/queries/overview";
import { cn } from "@/lib/utils";
import { fmtScore, scoreTextClass } from "@/lib/scoring";

export function RecentTrips({ trips }: { trips: OverviewRecentTrip[] }) {
  return (
    <Card>
      <CardHeader className="pb-2">
        <CardTitle className="text-sm font-medium text-muted-foreground">
          Recent trips
        </CardTitle>
      </CardHeader>
      <CardContent className="px-0">
        {trips.length === 0 ? (
          <div className="px-6 py-8 text-center text-sm text-muted-foreground">
            No trips uploaded yet.
          </div>
        ) : (
          <ul className="divide-y divide-border">
            {trips.map((t) => (
              <li key={t.trip_id}>
                <Link
                  href={`/drivers/${t.driver_id}/trips/${t.trip_id}`}
                  className="flex items-center justify-between gap-3 px-6 py-3 hover:bg-accent/40 transition-colors"
                >
                  <div className="min-w-0 flex-1">
                    <div className="text-sm font-medium truncate">
                      {t.driver_name}
                    </div>
                    <div className="text-xs text-muted-foreground">
                      {fmtTripWhen(t.started_at)} · {fmtDurDist(t)}
                    </div>
                  </div>
                  <div
                    className={cn(
                      "text-xl font-semibold tabular-nums shrink-0",
                      scoreTextClass(t.score),
                    )}
                  >
                    {fmtScore(t.score)}
                  </div>
                </Link>
              </li>
            ))}
          </ul>
        )}
      </CardContent>
    </Card>
  );
}

function fmtTripWhen(iso: string): string {
  const ts = new Date(iso).getTime();
  if (Number.isNaN(ts)) return "—";
  const diffMs = Date.now() - ts;
  const min = Math.floor(diffMs / 60000);
  if (min < 1) return "just now";
  if (min < 60) return `${min}m ago`;
  const hr = Math.floor(min / 60);
  if (hr < 24) return `${hr}h ago`;
  const day = Math.floor(hr / 24);
  if (day === 1) return "yesterday";
  if (day < 7) return `${day}d ago`;
  return new Date(ts).toLocaleDateString(undefined, {
    day: "2-digit",
    month: "short",
  });
}

function fmtDurDist(t: OverviewRecentTrip): string {
  const parts: string[] = [];
  if (t.duration_seconds !== null) {
    const min = Math.round(t.duration_seconds / 60);
    parts.push(`${min} min`);
  }
  if (t.distance_km !== null) {
    parts.push(`${t.distance_km.toFixed(1)} km`);
  }
  return parts.length > 0 ? parts.join(" · ") : "—";
}
