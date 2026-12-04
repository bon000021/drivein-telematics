// Collapsed-by-default section on the driver detail page listing
// trips the manager (or an admin) has excluded from scoring. Lets the
// manager see what they've put aside + restore any of them by
// clicking through to the per-trip detail page (where the
// ExclusionBar offers the Restore action).
//
// Server component — no interactivity here; the per-row Restore lives
// on the trip detail page so the manager sees the full trip context
// before un-excluding.

import Link from "next/link";
import { EyeOff } from "lucide-react";

import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import type { ExcludedTrip } from "@/lib/queries/excluded-trips";

export function ExcludedTripsSection({
  trips,
  driverId,
}: {
  trips: ExcludedTrip[];
  driverId: string;
}) {
  if (trips.length === 0) return null;
  return (
    <Card>
      <CardHeader className="pb-2">
        <CardTitle className="text-sm font-medium text-muted-foreground flex items-center gap-2">
          <EyeOff className="h-3.5 w-3.5" />
          Excluded trips ({trips.length})
        </CardTitle>
      </CardHeader>
      <CardContent className="px-0">
        <ul className="divide-y divide-border max-h-[20rem] overflow-y-auto">
          {trips.map((t) => (
            <li key={t.trip_id}>
              <Link
                href={`/drivers/${driverId}/trips/${t.trip_id}`}
                className="flex items-center justify-between gap-3 px-6 py-3 hover:bg-accent/40 transition-colors"
              >
                <div className="min-w-0 flex-1">
                  <div className="text-sm font-medium">
                    {fmtDate(t.started_at)}
                  </div>
                  <div className="text-xs text-muted-foreground truncate">
                    {fmtFacts(t)}
                  </div>
                  {t.exclusion_reason && (
                    <div className="text-xs text-muted-foreground italic mt-0.5 truncate">
                      &ldquo;{t.exclusion_reason}&rdquo;
                    </div>
                  )}
                </div>
                <div className="text-xs text-muted-foreground shrink-0 tabular-nums">
                  excluded {fmtRelative(t.excluded_at)}
                </div>
              </Link>
            </li>
          ))}
        </ul>
      </CardContent>
    </Card>
  );
}

function fmtDate(iso: string): string {
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return "—";
  return d.toLocaleString(undefined, {
    weekday: "short",
    day: "2-digit",
    month: "short",
    hour: "2-digit",
    minute: "2-digit",
  });
}

function fmtFacts(t: ExcludedTrip): string {
  const parts: string[] = [];
  if (t.duration_seconds !== null) {
    parts.push(`${Math.round(t.duration_seconds / 60)} min`);
  }
  if (t.distance_km !== null) parts.push(`${t.distance_km.toFixed(1)} km`);
  if (t.score !== null) parts.push(`would-be score ${t.score}`);
  return parts.length > 0 ? parts.join(" · ") : "—";
}

function fmtRelative(iso: string): string {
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
  if (day < 30) return `${day}d ago`;
  return new Date(iso).toLocaleDateString(undefined, {
    day: "2-digit",
    month: "short",
  });
}
