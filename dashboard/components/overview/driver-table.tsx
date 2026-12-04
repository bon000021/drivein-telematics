"use client";

// Sortable driver table.
//
// Columns: name, trips (7d), avg score (7d, colour-coded), trend
// (this week vs last week), last active.
//
// Default sort = avg score ascending (riskiest first), per the
// Part 3 spec. Click a column header to re-sort by that column.
// Sort state is local — no URL persistence yet; the dashboard is
// small enough that re-sorting on every nav isn't a concern.
//
// The whole row is clickable (per spec — drill into per-driver
// detail in Milestone 3); for now the link target just goes to
// /drivers/[id] which renders the M3 placeholder.

import { useMemo, useState } from "react";
import Link from "next/link";
import { ArrowDown, ArrowUp, ArrowUpDown, Minus, TrendingDown, TrendingUp } from "lucide-react";

import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table";
import type { OverviewDriverRow } from "@/lib/queries/overview";
import { cn } from "@/lib/utils";
import { fmtScore, scoreTextClass } from "@/lib/scoring";

type SortKey = "driver_name" | "trips_7d" | "avg_score_7d" | "last_active_at";
type SortDir = "asc" | "desc";

const TREND_DEAD_BAND = 1.5; // pts difference to count as up/down

export function DriverTable({ drivers }: { drivers: OverviewDriverRow[] }) {
  const [sortKey, setSortKey] = useState<SortKey>("avg_score_7d");
  const [sortDir, setSortDir] = useState<SortDir>("asc");

  const sorted = useMemo(() => {
    const copy = [...drivers];
    copy.sort((a, b) => {
      const dir = sortDir === "asc" ? 1 : -1;
      const av = a[sortKey];
      const bv = b[sortKey];
      // Push nulls/undefined to the bottom regardless of dir.
      if (av === null || av === undefined) return 1;
      if (bv === null || bv === undefined) return -1;
      if (av < bv) return -dir;
      if (av > bv) return dir;
      return 0;
    });
    return copy;
  }, [drivers, sortKey, sortDir]);

  function toggleSort(key: SortKey) {
    if (key === sortKey) {
      setSortDir((d) => (d === "asc" ? "desc" : "asc"));
    } else {
      setSortKey(key);
      // Sensible defaults per column type — numeric scores go asc
      // (riskiest first), counts + dates go desc (most first).
      setSortDir(
        key === "avg_score_7d" || key === "driver_name" ? "asc" : "desc",
      );
    }
  }

  if (drivers.length === 0) {
    return (
      <div className="rounded-md border border-border bg-card p-8 text-center text-sm text-muted-foreground">
        No drivers on this fleet yet. Add drivers via the Supabase
        dashboard (Milestone 5 will bring management UI in-app).
      </div>
    );
  }

  return (
    <div className="rounded-md border border-border bg-card">
      <Table>
        <TableHeader>
          <TableRow>
            <SortableHead
              label="Driver"
              col="driver_name"
              sortKey={sortKey}
              sortDir={sortDir}
              onClick={toggleSort}
            />
            <SortableHead
              label="Trips (7d)"
              col="trips_7d"
              sortKey={sortKey}
              sortDir={sortDir}
              onClick={toggleSort}
              align="right"
            />
            <SortableHead
              label="Avg score"
              col="avg_score_7d"
              sortKey={sortKey}
              sortDir={sortDir}
              onClick={toggleSort}
              align="right"
            />
            <TableHead className="text-right">Trend</TableHead>
            <SortableHead
              label="Last active"
              col="last_active_at"
              sortKey={sortKey}
              sortDir={sortDir}
              onClick={toggleSort}
              align="right"
            />
          </TableRow>
        </TableHeader>
        <TableBody>
          {sorted.map((d) => (
            <TableRow
              key={d.driver_id}
              className="cursor-pointer hover:bg-accent/40"
            >
              <TableCell>
                <Link
                  href={`/drivers/${d.driver_id}`}
                  className="block py-1 -my-1"
                >
                  <div className="font-medium">{d.driver_name}</div>
                  <div className="text-xs text-muted-foreground">
                    {fmtVehicleClass(d.vehicle_class)}
                  </div>
                </Link>
              </TableCell>
              <TableCell className="text-right tabular-nums">
                {d.trips_7d}
              </TableCell>
              <TableCell
                className={cn(
                  "text-right tabular-nums font-medium",
                  scoreTextClass(d.avg_score_7d),
                )}
              >
                {fmtScore(d.avg_score_7d)}
              </TableCell>
              <TableCell className="text-right">
                <TrendCell
                  current={d.avg_score_7d}
                  previous={d.avg_score_prev_7d}
                />
              </TableCell>
              <TableCell className="text-right text-muted-foreground tabular-nums">
                {fmtRelativeTime(d.last_active_at)}
              </TableCell>
            </TableRow>
          ))}
        </TableBody>
      </Table>
    </div>
  );
}

function SortableHead({
  label,
  col,
  sortKey,
  sortDir,
  onClick,
  align = "left",
}: {
  label: string;
  col: SortKey;
  sortKey: SortKey;
  sortDir: SortDir;
  onClick: (k: SortKey) => void;
  align?: "left" | "right";
}) {
  const active = sortKey === col;
  const Arrow = !active ? ArrowUpDown : sortDir === "asc" ? ArrowUp : ArrowDown;
  return (
    <TableHead className={align === "right" ? "text-right" : undefined}>
      <button
        type="button"
        onClick={() => onClick(col)}
        className={cn(
          "inline-flex items-center gap-1 text-xs font-medium uppercase tracking-wide",
          "text-muted-foreground hover:text-foreground transition-colors",
          align === "right" && "flex-row-reverse",
        )}
      >
        {label}
        <Arrow
          className={cn(
            "h-3 w-3",
            active ? "text-foreground" : "opacity-50",
          )}
        />
      </button>
    </TableHead>
  );
}

function TrendCell({
  current,
  previous,
}: {
  current: number | null;
  previous: number | null;
}) {
  if (
    current === null ||
    previous === null ||
    current === undefined ||
    previous === undefined
  ) {
    return <span className="text-muted-foreground">—</span>;
  }
  const diff = current - previous;
  if (Math.abs(diff) < TREND_DEAD_BAND) {
    return (
      <span className="inline-flex items-center gap-1 text-muted-foreground">
        <Minus className="h-3.5 w-3.5" />
        flat
      </span>
    );
  }
  if (diff > 0) {
    return (
      <span className="inline-flex items-center gap-1 text-[color:hsl(var(--score-good))]">
        <TrendingUp className="h-3.5 w-3.5" />
        {`+${diff.toFixed(1)}`}
      </span>
    );
  }
  return (
    <span className="inline-flex items-center gap-1 text-[color:hsl(var(--score-bad))]">
      <TrendingDown className="h-3.5 w-3.5" />
      {diff.toFixed(1)}
    </span>
  );
}

// "5m ago" / "3h ago" / "Yesterday" / "3d ago" / dd MMM if older.
function fmtRelativeTime(iso: string | null): string {
  if (!iso) return "Never";
  const ts = new Date(iso).getTime();
  if (Number.isNaN(ts)) return "Never";
  const diffMs = Date.now() - ts;
  const sec = Math.floor(diffMs / 1000);
  if (sec < 60) return `${sec}s ago`;
  const min = Math.floor(sec / 60);
  if (min < 60) return `${min}m ago`;
  const hr = Math.floor(min / 60);
  if (hr < 24) return `${hr}h ago`;
  const day = Math.floor(hr / 24);
  if (day === 1) return "Yesterday";
  if (day < 7) return `${day}d ago`;
  // Older than a week — show date.
  const d = new Date(ts);
  return d.toLocaleDateString(undefined, { day: "2-digit", month: "short" });
}

function fmtVehicleClass(cls: string | null | undefined): string {
  switch (cls) {
    case "car":
      return "Car";
    case "auto_rickshaw":
      return "Auto-rickshaw";
    case "school_van":
      return "School van";
    case "bus":
      return "Bus";
    default:
      return cls ?? "—";
  }
}
