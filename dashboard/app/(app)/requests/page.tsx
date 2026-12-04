// /requests — driver-initiated trip-deletion requests awaiting fleet
// manager review. Surfaces pending requests first with the
// intelligence-layer recommendation chip so the manager can triage
// quickly. Resolved requests fall through underneath for context.
//
// Visible to any signed-in viewer; rows are RLS-scoped to the fleets
// they belong to (or all of them for DriveIn admins). Per migration
// 010, fleet managers can read + update only their own fleet's
// requests.

import Link from "next/link";
import { CheckCircle2, Clock, XCircle, AlertCircle } from "lucide-react";

import { createSupabaseServerClient } from "@/lib/supabase/server";
import { loadViewer } from "@/lib/auth/viewer";
import {
  loadDeletionRequests,
  type DeletionRequest,
} from "@/lib/queries/deletion-requests";
import { RequestActions } from "@/components/requests/request-actions";
import { cn } from "@/lib/utils";

export const dynamic = "force-dynamic";

export default async function RequestsPage() {
  const viewer = await loadViewer();
  if (!viewer) return null;

  const supabase = await createSupabaseServerClient();
  // Admins see across every fleet; managers see their own (RLS-scoped).
  const rows = await loadDeletionRequests(supabase, { limit: 100 });

  const pending = rows.filter((r) => r.status === "pending");
  const resolved = rows.filter((r) => r.status !== "pending");

  return (
    <div className="p-6 md:p-8 space-y-6 max-w-5xl mx-auto">
      <header className="space-y-1">
        <p className="text-xs uppercase tracking-wide text-muted-foreground">
          Driver requests
        </p>
        <h1 className="text-2xl font-semibold tracking-tight">
          Trip deletion requests
        </h1>
        <p className="text-sm text-muted-foreground">
          {pending.length} pending · {resolved.length} resolved
          {viewer.isDriveInAdmin && " · across every fleet"}
        </p>
      </header>

      {pending.length === 0 && resolved.length === 0 ? (
        <EmptyState />
      ) : (
        <div className="space-y-8">
          {pending.length > 0 && (
            <section className="space-y-3">
              <h2 className="text-sm font-medium text-muted-foreground">
                Pending
              </h2>
              <ul className="space-y-2">
                {pending.map((row) => (
                  <RequestRow
                    key={row.id}
                    row={row}
                    showAdminFleet={viewer.isDriveInAdmin}
                  />
                ))}
              </ul>
            </section>
          )}

          {resolved.length > 0 && (
            <section className="space-y-3">
              <h2 className="text-sm font-medium text-muted-foreground">
                Resolved
              </h2>
              <ul className="space-y-2">
                {resolved.map((row) => (
                  <RequestRow
                    key={row.id}
                    row={row}
                    showAdminFleet={viewer.isDriveInAdmin}
                  />
                ))}
              </ul>
            </section>
          )}
        </div>
      )}
    </div>
  );
}

function EmptyState() {
  return (
    <div className="rounded-md border border-border bg-card p-12 text-center text-sm text-muted-foreground">
      No deletion requests yet. Drivers can request deletion of a trip
      from their phone app — they show up here for review.
    </div>
  );
}

function RequestRow({
  row,
  showAdminFleet,
}: {
  row: DeletionRequest;
  showAdminFleet: boolean;
}) {
  const isPending = row.status === "pending";
  return (
    <li className="rounded-md border border-border bg-card p-4 space-y-3">
      <div className="flex items-start justify-between gap-3">
        <div className="min-w-0 flex-1 space-y-1">
          <div className="flex items-baseline gap-2 flex-wrap">
            <span className="text-sm font-medium">
              {row.driver?.name ?? "(unknown driver)"}
            </span>
            {showAdminFleet && row.fleet?.name && (
              <span className="text-xs text-muted-foreground">
                · {row.fleet.name}
              </span>
            )}
            <RecommendationChip recommendation={row.recommendation} />
            <StatusChip status={row.status} />
          </div>
          {row.reason && (
            <p className="text-sm text-muted-foreground italic">
              &ldquo;{row.reason}&rdquo;
            </p>
          )}
          <TripFacts row={row} />
        </div>
        <time
          dateTime={row.created_at}
          className="text-xs text-muted-foreground tabular-nums shrink-0"
        >
          {fmtWhen(row.created_at)}
        </time>
      </div>

      <div className="flex items-center gap-2 flex-wrap">
        {row.trip && (
          <Link
            href={`/drivers/${row.driver_id}/trips/${row.trip_id}`}
            className="text-xs font-medium text-primary hover:underline"
          >
            Review trip →
          </Link>
        )}
        {isPending && <RequestActions requestId={row.id} />}
        {!isPending && row.resolved_at && (
          <span className="text-xs text-muted-foreground">
            {row.status} {fmtWhen(row.resolved_at)}
          </span>
        )}
      </div>
    </li>
  );
}

function TripFacts({ row }: { row: DeletionRequest }) {
  const t = row.trip;
  if (!t) {
    return (
      <p className="text-xs text-muted-foreground">
        Trip no longer in the database — already approved or hard-deleted.
      </p>
    );
  }
  const parts: string[] = [];
  if (t.distance_km !== null) parts.push(`${t.distance_km.toFixed(1)} km`);
  if (t.duration_seconds !== null) {
    parts.push(`${Math.round(t.duration_seconds / 60)} min`);
  }
  if (t.max_speed_kmh !== null) {
    parts.push(`${Math.round(t.max_speed_kmh)} km/h max`);
  }
  if (t.score !== null) parts.push(`score ${t.score}`);
  return (
    <p className="text-xs text-muted-foreground tabular-nums">
      {parts.join(" · ")}
    </p>
  );
}

function RecommendationChip({
  recommendation,
}: {
  recommendation: DeletionRequest["recommendation"];
}) {
  const config = {
    safe_to_approve: {
      label: "Safe to approve",
      cls: "bg-emerald-500/10 text-emerald-600 border-emerald-500/30",
      Icon: CheckCircle2,
    },
    review_first: {
      label: "Review first",
      cls: "bg-amber-500/10 text-amber-600 border-amber-500/30",
      Icon: AlertCircle,
    },
    no_recommendation: {
      label: "No recommendation",
      cls: "bg-muted text-muted-foreground border-border",
      Icon: Clock,
    },
  }[recommendation];
  const { label, cls, Icon } = config;
  return (
    <span
      className={cn(
        "inline-flex items-center gap-1 rounded-full border px-2 py-0.5 text-[10px] font-medium",
        cls,
      )}
    >
      <Icon className="h-3 w-3" />
      {label}
    </span>
  );
}

function StatusChip({ status }: { status: DeletionRequest["status"] }) {
  if (status === "pending") return null;
  const isApproved = status === "approved";
  return (
    <span
      className={cn(
        "inline-flex items-center gap-1 rounded-full border px-2 py-0.5 text-[10px] font-medium",
        isApproved
          ? "bg-emerald-500/10 text-emerald-600 border-emerald-500/30"
          : "bg-rose-500/10 text-rose-600 border-rose-500/30",
      )}
    >
      {isApproved ? (
        <CheckCircle2 className="h-3 w-3" />
      ) : (
        <XCircle className="h-3 w-3" />
      )}
      {status}
    </span>
  );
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
