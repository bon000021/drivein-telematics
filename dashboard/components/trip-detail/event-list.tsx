// Chronological list of every harsh event on this trip — kept AND
// filtered — so the manager can see what the engine considered AND
// what it discarded. Filtered events are styled muted; kept events
// in the relevant accent colour.

import {
  AlertOctagon,
  ArrowDown,
  ArrowUp,
  CornerUpLeft,
} from "lucide-react";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import type { TripDetailEvent } from "@/lib/queries/trip-detail";
import { cn } from "@/lib/utils";

export function EventList({
  events,
  tripStartedAt,
}: {
  events: TripDetailEvent[];
  tripStartedAt: string;
}) {
  // Sort chronologically (ISO strings compare lexically).
  const sorted = [...events].sort((a, b) => a.at.localeCompare(b.at));
  const startMs = new Date(tripStartedAt).getTime();

  return (
    <Card>
      <CardHeader className="pb-2">
        <CardTitle className="text-sm font-medium text-muted-foreground">
          Events ({events.length})
        </CardTitle>
      </CardHeader>
      <CardContent className="px-0">
        {sorted.length === 0 ? (
          <p className="px-6 py-6 text-sm text-muted-foreground text-center">
            No harsh events detected on this trip.
          </p>
        ) : (
          <ul className="divide-y divide-border max-h-[28rem] overflow-y-auto">
            {sorted.map((e, i) => (
              <li
                key={i}
                className="flex items-start gap-3 px-6 py-3"
              >
                <EventIcon type={e.type} kept={e.kept} />
                <div className="min-w-0 flex-1">
                  <div className="flex items-baseline justify-between gap-2">
                    <span
                      className={cn(
                        "text-sm font-medium",
                        !e.kept && "text-muted-foreground",
                      )}
                    >
                      {labelFor(e.type)} (tier {e.severity})
                    </span>
                    <span className="text-xs text-muted-foreground tabular-nums shrink-0">
                      {fmtOffset(e.at, startMs)}
                    </span>
                  </div>
                  <div className="text-xs text-muted-foreground mt-0.5">
                    {e.speed_kmh !== null
                      ? `${Math.round(e.speed_kmh)} km/h`
                      : "—"}
                    {!e.kept && " · filtered (low-confidence)"}
                  </div>
                </div>
              </li>
            ))}
          </ul>
        )}
      </CardContent>
    </Card>
  );
}

function EventIcon({ type, kept }: { type: string; kept: boolean }) {
  const colourClass = !kept
    ? "text-muted-foreground"
    : type === "TURN"
      ? "text-[color:hsl(var(--score-warn))]"
      : type === "CRASH"
        ? "text-[color:hsl(var(--score-bad))]"
        : "text-[color:hsl(var(--score-bad))]";
  const Icon =
    type === "TURN"
      ? CornerUpLeft
      : type === "ACCEL"
        ? ArrowUp
        : type === "CRASH"
          ? AlertOctagon
          : ArrowDown;
  return (
    <div
      className={cn(
        "shrink-0 h-7 w-7 rounded-md grid place-items-center bg-muted/50",
      )}
    >
      <Icon className={cn("h-4 w-4", colourClass)} />
    </div>
  );
}

function labelFor(type: string): string {
  switch (type) {
    case "BRAKE": return "Hard brake";
    case "ACCEL": return "Hard acceleration";
    case "TURN": return "Sharp turn";
    case "CRASH": return "Crash-level event";
    default: return type;
  }
}

function fmtOffset(eventAt: string, tripStartMs: number): string {
  const ms = new Date(eventAt).getTime() - tripStartMs;
  if (Number.isNaN(ms) || ms < 0) return "—";
  const s = Math.round(ms / 1000);
  const m = Math.floor(s / 60);
  const rem = s % 60;
  if (m === 0) return `+${rem}s`;
  return `+${m}m ${rem.toString().padStart(2, "0")}s`;
}
