// GET /api/exports/trips?range=7d|30d|90d|all&fleet=<uuid>
//
// Streams a CSV of all trips for the viewer's fleet within the
// requested date range. RLS scopes the query to fleets the viewer
// belongs to; passing a fleet they don't belong to → empty CSV.
//
// One audit row written (action `trip.csv_export`) capturing the
// date range + driver count + row count so the DriveIn admin
// audit page can show what was pulled.
//
// Why a route handler not a server action: server actions are for
// mutations + return JSON; CSV download is a file-stream response,
// which route handlers do natively via `new Response(stream, ...)`.

import { NextResponse, type NextRequest } from "next/server";

import { createSupabaseServerClient } from "@/lib/supabase/server";
import { loadViewer } from "@/lib/auth/viewer";
import { logAction } from "@/lib/audit";
import { csvRow } from "@/lib/csv";

type Range = "7d" | "30d" | "90d" | "all";

const RANGE_DAYS: Record<Range, number | null> = {
  "7d": 7,
  "30d": 30,
  "90d": 90,
  all: null,
};

function parseRange(s: string | null): Range {
  if (s === "7d" || s === "30d" || s === "90d" || s === "all") return s;
  return "30d"; // default
}

export async function GET(request: NextRequest) {
  const viewer = await loadViewer();
  if (!viewer) {
    return NextResponse.json({ error: "not signed in" }, { status: 401 });
  }

  const url = new URL(request.url);
  const range = parseRange(url.searchParams.get("range"));
  const fleetParam = url.searchParams.get("fleet");

  // Caller can pin a specific fleet; otherwise default to their
  // first one. Either way, verify they actually belong to it —
  // RLS would catch this too, but failing fast saves a query.
  const fleetId = fleetParam ?? viewer.fleets[0]?.id;
  if (!fleetId) {
    return NextResponse.json({ error: "no fleet to export" }, { status: 400 });
  }
  if (!viewer.fleets.some((f) => f.id === fleetId)) {
    return NextResponse.json(
      { error: "you don't have access to that fleet" },
      { status: 403 },
    );
  }

  const days = RANGE_DAYS[range];
  const sinceIso =
    days === null
      ? null
      : new Date(Date.now() - days * 24 * 60 * 60 * 1000).toISOString();

  const supabase = await createSupabaseServerClient();

  // Resolve fleet name for the filename + audit metadata.
  const fleetName =
    viewer.fleets.find((f) => f.id === fleetId)?.name ?? "fleet";

  // Pull trips + the driver name embed. Order chronologically
  // (oldest first) — most CSV analysts read time forward.
  let query = supabase
    .from("trips")
    .select(
      "trip_id, driver_id, started_at, ended_at, score, distance_km, duration_seconds, max_speed_kmh, subscores, counts, vehicle_class, app_version, drivers(name)",
    )
    .eq("fleet_id", fleetId)
    .order("started_at", { ascending: true });
  if (sinceIso) query = query.gte("started_at", sinceIso);

  const { data, error } = await query;
  if (error) {
    return NextResponse.json({ error: error.message }, { status: 500 });
  }

  // Build CSV body. Single string is fine for pilot volume — at
  // 100 drivers × 30 trips/mo × 12 months ≈ 36k rows, well under
  // any memory pressure. Switch to a true stream if we ever cross
  // ~500k rows.
  const header = csvRow([
    "trip_id",
    "driver_id",
    "driver_name",
    "vehicle_class",
    "started_at",
    "ended_at",
    "score",
    "distance_km",
    "duration_seconds",
    "max_speed_kmh",
    "smoothness",
    "speed",
    "context",
    "consistency",
    "harsh_brake",
    "harsh_accel",
    "sharp_turn",
    "crash",
    "speeding_seconds",
    "app_version",
  ]);

  const rows: string[] = [header];
  for (const t of data ?? []) {
    const subs = (t.subscores ?? {}) as Record<string, number>;
    const counts = (t.counts ?? {}) as Record<string, number>;
    const driverEmbed = Array.isArray(t.drivers) ? t.drivers[0] : t.drivers;
    rows.push(
      csvRow([
        t.trip_id,
        t.driver_id,
        driverEmbed?.name ?? "(unknown driver)",
        t.vehicle_class,
        t.started_at,
        t.ended_at,
        t.score,
        t.distance_km,
        t.duration_seconds,
        t.max_speed_kmh,
        subs.smoothness,
        subs.speed,
        subs.context,
        subs.consistency,
        counts.brake,
        counts.accel,
        counts.turn,
        counts.crash,
        counts.speeding_seconds,
        t.app_version,
      ]),
    );
  }
  const body = rows.join("");

  // Distinct driver count, for the audit metadata.
  const driverCount = new Set(
    (data ?? []).map((t) => t.driver_id as string),
  ).size;

  // Audit the export BEFORE returning the response. If logging
  // fails the user gets an error instead of the file — by design
  // (audit miss = action failure).
  try {
    await logAction(supabase, viewer, {
      fleetId,
      action: "trip.csv_export",
      targetType: "csv_export",
      targetId: `csv:${range}:${new Date().toISOString()}`,
      metadata: {
        range,
        row_count: data?.length ?? 0,
        driver_count: driverCount,
        fleet_name: fleetName,
      },
    });
  } catch (e) {
    return NextResponse.json(
      { error: `audit log write failed: ${(e as Error).message}` },
      { status: 500 },
    );
  }

  const slug = fleetName
    .toLowerCase()
    .replace(/[^a-z0-9]+/g, "-")
    .replace(/^-|-$/g, "");
  const date = new Date().toISOString().slice(0, 10);
  const filename = `drivein-trips-${slug}-${range}-${date}.csv`;

  return new Response(body, {
    status: 200,
    headers: {
      "content-type": "text/csv; charset=utf-8",
      "content-disposition": `attachment; filename="${filename}"`,
      "cache-control": "no-store",
    },
  });
}
