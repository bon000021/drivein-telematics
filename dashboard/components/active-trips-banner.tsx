"use client";

// Compact "X drivers active now" banner. Shown at the top of overview
// pages (fleet overview + admin cross-fleet). Polls every 30 seconds
// via a simple useEffect timer — keeps the dependency surface tiny;
// adopt SWR if multiple consumers want the data later.
//
// Stays mounted (empty) when no drivers are active so the banner
// doesn't pop in/out as trips start/end during a viewing session.
// Each row is a click-through to the driver detail page; clicking a
// fleet name on admin view filters to that fleet.

import { useEffect, useState } from "react";
import Link from "next/link";
import { Activity } from "lucide-react";

import type { ActiveTrip } from "@/lib/queries/active-trips";

export function ActiveTripsBanner({
  initial,
  showFleet,
}: {
  initial: ActiveTrip[];
  // When true (admin path), show the fleet name on each row. Fleet-
  // manager view doesn't need it — only one fleet visible to them.
  showFleet: boolean;
}) {
  const [rows, setRows] = useState<ActiveTrip[]>(initial);
  // Tick state forces a re-render every 5 seconds so the elapsed-time
  // label on each row stays current between fetches.
  const [, setTick] = useState(0);

  useEffect(() => {
    // Re-fetch on tab focus + every 30 seconds. Same cadence as the
    // phone's heartbeat so the banner stays roughly in sync.
    let alive = true;
    async function refresh() {
      try {
        const res = await fetch("/api/active-trips", { cache: "no-store" });
        if (!res.ok) return;
        const next = (await res.json()) as ActiveTrip[];
        if (alive) setRows(next);
      } catch {
        // Silent — banner is best-effort.
      }
    }
    const fetchInterval = setInterval(refresh, 30_000);
    const tickInterval = setInterval(() => setTick((t) => t + 1), 5_000);
    function onFocus() {
      refresh();
    }
    window.addEventListener("focus", onFocus);
    return () => {
      alive = false;
      clearInterval(fetchInterval);
      clearInterval(tickInterval);
      window.removeEventListener("focus", onFocus);
    };
  }, []);

  if (rows.length === 0) return null;

  return (
    <div className="rounded-md border border-emerald-500/30 bg-emerald-500/[0.06] px-4 py-3 space-y-2">
      <div className="flex items-center gap-2 text-xs font-medium text-emerald-600">
        <span className="relative inline-flex">
          <span className="absolute inline-flex h-2 w-2 rounded-full bg-emerald-500 opacity-75 animate-ping" />
          <span className="relative inline-flex h-2 w-2 rounded-full bg-emerald-500" />
        </span>
        <Activity className="h-3.5 w-3.5" />
        {rows.length} driver{rows.length === 1 ? "" : "s"} active now
      </div>
      <ul className="divide-y divide-emerald-500/15">
        {rows.map((r) => (
          <li
            key={r.driver_id}
            className="py-1.5 flex items-baseline justify-between gap-3"
          >
            <Link
              href={`/drivers/${r.driver_id}`}
              className="text-sm font-medium hover:underline truncate"
            >
              {r.driver?.name ?? "(unknown driver)"}
            </Link>
            <div className="flex items-baseline gap-3 text-xs text-muted-foreground tabular-nums shrink-0">
              {showFleet && r.fleet?.name && (
                <span className="truncate max-w-[10rem]">{r.fleet.name}</span>
              )}
              <span>{fmtDuration(r.started_at)}</span>
              <span>{fmtDistance(r.distance_km)}</span>
            </div>
          </li>
        ))}
      </ul>
    </div>
  );
}

function fmtDuration(startedIso: string): string {
  const start = Date.parse(startedIso);
  if (!Number.isFinite(start)) return "—";
  const sec = Math.max(0, Math.floor((Date.now() - start) / 1000));
  if (sec < 60) return `${sec}s`;
  const min = Math.floor(sec / 60);
  if (min < 60) return `${min} min`;
  const hr = Math.floor(min / 60);
  const remMin = min % 60;
  return `${hr}h ${remMin}m`;
}

function fmtDistance(km: number | null): string {
  if (km === null || !Number.isFinite(km)) return "—";
  if (km < 1) return `${Math.round(km * 1000)} m`;
  return `${km.toFixed(1)} km`;
}
