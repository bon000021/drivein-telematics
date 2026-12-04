// /admin/activity — DriveIn admin audit log viewer.
//
// Shows the last 100 actions across every fleet, newest first.
// Each row gets a human-rendered summary line synthesised from
// the (action, metadata) pair — no schema-wide UI, just a switch
// statement that handles the action namespaces we currently emit.
//
// Filter by fleet is via ?fleet=<id> URL param (the cross-fleet
// overview links into this with the param pre-filled). No other
// filtering yet — add when there are more rows than a manual
// scroll can handle.

import Link from "next/link";
import { notFound } from "next/navigation";
import { Shield } from "lucide-react";

import { createSupabaseServerClient } from "@/lib/supabase/server";
import { loadViewer } from "@/lib/auth/viewer";
import { loadRecentAuditLog, type AuditLogRow } from "@/lib/queries/audit";

export default async function AdminActivityPage({
  searchParams,
}: {
  searchParams: Promise<{ fleet?: string }>;
}) {
  const viewer = await loadViewer();
  if (!viewer?.isDriveInAdmin) notFound();

  const { fleet: fleetFilter } = await searchParams;
  const supabase = await createSupabaseServerClient();
  const rows = await loadRecentAuditLog(supabase, {
    limit: 100,
    fleetId: fleetFilter,
  });

  return (
    <div className="p-6 md:p-8 space-y-6 max-w-5xl mx-auto">
      <header className="space-y-1">
        <p className="text-xs uppercase tracking-wide text-muted-foreground">
          DriveIn admin
        </p>
        <h1 className="text-2xl font-semibold tracking-tight">Activity log</h1>
        <p className="text-sm text-muted-foreground">
          Newest {rows.length} action{rows.length === 1 ? "" : "s"}
          {fleetFilter ? " for this fleet" : " across every fleet"}.
          Fleet managers can&apos;t see this — admin-only by design.
        </p>
        {fleetFilter && (
          <Link
            href="/admin/activity"
            className="inline-block text-xs text-primary hover:underline pt-1"
          >
            Clear fleet filter
          </Link>
        )}
      </header>

      {rows.length === 0 ? (
        <div className="rounded-md border border-border bg-card p-12 text-center text-sm text-muted-foreground">
          No audit entries yet. Actions are recorded as fleet managers
          add/edit/delete drivers, export CSVs, etc.
        </div>
      ) : (
        <ul className="space-y-2">
          {rows.map((row) => (
            <AuditRow key={row.id} row={row} />
          ))}
        </ul>
      )}
    </div>
  );
}

function AuditRow({ row }: { row: AuditLogRow }) {
  const summary = renderAction(row);
  const isAdmin = row.actor_kind === "drivein_admin";
  return (
    <li className="rounded-md border border-border bg-card px-4 py-3 flex items-start gap-3">
      <div className="shrink-0 mt-0.5">
        {isAdmin ? (
          <Shield className="h-4 w-4 text-primary" />
        ) : (
          <div className="h-4 w-4 rounded-full bg-muted" />
        )}
      </div>
      <div className="min-w-0 flex-1">
        <div className="flex items-baseline justify-between gap-4">
          <div className="text-sm">
            <span className="font-medium">{row.actor_email}</span>
            {isAdmin && (
              <span className="ml-1 text-xs text-primary">[admin]</span>
            )}
            <span className="text-muted-foreground"> · </span>
            <Link
              href={`/admin/fleets/${row.fleet_id}`}
              className="text-muted-foreground hover:text-foreground hover:underline"
            >
              {row.fleet_name}
            </Link>
          </div>
          <time
            dateTime={row.created_at}
            className="text-xs text-muted-foreground tabular-nums shrink-0"
          >
            {fmtWhen(row.created_at)}
          </time>
        </div>
        <div className="text-sm text-muted-foreground mt-0.5">{summary}</div>
      </div>
    </li>
  );
}

/// Synthesise a human summary line from (action, metadata). New
/// action namespaces need a case here — falls back to the raw
/// action name so we at least see SOMETHING for unknown actions.
function renderAction(row: AuditLogRow): string {
  const md = row.metadata ?? {};
  switch (row.action) {
    case "driver.create":
      return `added driver "${md.name as string}" (${md.vehicle_class as string})`;
    case "driver.update": {
      const before = (md.before as Record<string, unknown> | undefined) ?? {};
      const after = (md.after as Record<string, unknown> | undefined) ?? {};
      const changed: string[] = [];
      if (before.name !== after.name) changed.push("name");
      if (before.phone !== after.phone) changed.push("phone");
      if (before.email !== after.email) changed.push("email");
      if (before.vehicle_class !== after.vehicle_class)
        changed.push("vehicle class");
      return changed.length === 0
        ? `edited a driver (no field changes)`
        : `edited driver "${after.name as string}" — changed ${changed.join(", ")}`;
    }
    case "driver.deactivate":
      return `deactivated driver "${md.name_snapshot as string}" (${md.trip_count_snapshot as number} trips retained)`;
    case "driver.approve":
      return `approved self-registered driver "${md.name_snapshot as string}"${md.phone_snapshot ? ` (${md.phone_snapshot as string})` : ""}`;
    case "trip.csv_export":
      return `exported CSV (${md.range as string}, ${md.row_count as number} trips, ${md.driver_count as number} drivers)`;
    case "trip.exclude": {
      const reason = (md.reason as string | null) ?? null;
      return reason
        ? `excluded a trip from scoring — "${reason}"`
        : `excluded a trip from scoring`;
    }
    case "trip.unexclude":
      return `restored a previously excluded trip`;
    case "trip_deletion_request.approve":
      return `approved a deletion request — trip permanently deleted`;
    case "trip_deletion_request.reject": {
      const note = (md.reviewer_note as string | null) ?? null;
      return note
        ? `rejected a deletion request — "${note}"`
        : `rejected a deletion request`;
    }
    default:
      return row.action;
  }
}

function fmtWhen(iso: string): string {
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
  return new Date(iso).toLocaleDateString(undefined, {
    day: "2-digit",
    month: "short",
  });
}
