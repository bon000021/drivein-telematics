// All trips for this driver in the last 30 days. Click → per-trip
// detail (Milestone 4). Shows date + duration + distance + score,
// score colour-banded.

import Link from "next/link";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import type { DriverDetailTrip } from "@/lib/queries/driver-detail";
import { cn } from "@/lib/utils";
import { fmtScore, scoreTextClass } from "@/lib/scoring";

export function DriverTripsList({
  trips,
  driverId,
}: {
  trips: DriverDetailTrip[];
  driverId: string;
}) {
  return (
    <Card>
      <CardHeader className="pb-2">
        <CardTitle className="text-sm font-medium text-muted-foreground">
          Trips ({trips.length} in last 30 days)
        </CardTitle>
      </CardHeader>
      <CardContent className="px-0">
        {trips.length === 0 ? (
          <div className="px-6 py-8 text-center text-sm text-muted-foreground">
            No trips uploaded in the last 30 days.
          </div>
        ) : (
          <ul className="divide-y divide-border max-h-[28rem] overflow-y-auto">
            {trips.map((t) => (
              <li key={t.trip_id}>
                <Link
                  href={`/drivers/${driverId}/trips/${t.trip_id}`}
                  className="flex items-center justify-between gap-3 px-6 py-3 hover:bg-accent/40 transition-colors"
                >
                  <div className="min-w-0 flex-1">
                    <div className="text-sm font-medium">
                      {fmtDateRange(t.started_at, t.ended_at)}
                    </div>
                    <div className="text-xs text-muted-foreground">
                      {fmtDurDist(t)}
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

function fmtDateRange(startedIso: string, endedIso: string): string {
  const start = new Date(startedIso);
  const end = new Date(endedIso);
  if (Number.isNaN(start.getTime())) return "—";
  const datePart = start.toLocaleDateString(undefined, {
    weekday: "short",
    day: "2-digit",
    month: "short",
  });
  const startTime = start.toLocaleTimeString(undefined, {
    hour: "2-digit",
    minute: "2-digit",
  });
  if (Number.isNaN(end.getTime())) return `${datePart} · ${startTime}`;
  const endTime = end.toLocaleTimeString(undefined, {
    hour: "2-digit",
    minute: "2-digit",
  });
  return `${datePart} · ${startTime} → ${endTime}`;
}

function fmtDurDist(t: DriverDetailTrip): string {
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
