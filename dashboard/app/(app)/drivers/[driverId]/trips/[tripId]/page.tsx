// Per-trip detail page — mirror of the phone app's trip summary
// screen, scoped to a fleet manager's lens.
//
// Layout:
//   ┌────────────────────────────────────────────────┐
//   │  ← Ravi's trips                              │
//   │  Sat 24 May · 14:30                           │
//   ├────────────────────────────┬──────────────────┤
//   │  ScoreHeader (big + 4 subs)│  TripStats card  │
//   ├────────────────────────────┴──────────────────┤
//   │  Route map (polyline + event pins)            │
//   ├────────────────────────────────────────────────┤
//   │  Event list (chronological)                   │
//   └────────────────────────────────────────────────┘

import Link from "next/link";
import { ArrowLeft } from "lucide-react";
import { notFound } from "next/navigation";

import { createSupabaseServerClient } from "@/lib/supabase/server";
import { loadTripDetail } from "@/lib/queries/trip-detail";
import { ScoreHeader } from "@/components/trip-detail/score-header";
import { TripStats } from "@/components/trip-detail/trip-stats";
import { RouteMap } from "@/components/trip-detail/route-map";
import { EventList } from "@/components/trip-detail/event-list";
import { ExclusionBar } from "@/components/trip-detail/exclusion-bar";

export const dynamic = "force-dynamic";

export default async function TripDetailPage({
  params,
}: {
  params: Promise<{ driverId: string; tripId: string }>;
}) {
  const { driverId, tripId } = await params;
  const supabase = await createSupabaseServerClient();
  const trip = await loadTripDetail(supabase, tripId);

  if (!trip) notFound();

  // Defensive: URL says trip belongs to driverId but DB might
  // disagree. If they differ, redirect the breadcrumb to the
  // correct driver page.
  const breadcrumbDriverId =
    trip.driver_id === driverId ? driverId : trip.driver_id;

  return (
    <div className="p-6 md:p-8 space-y-6 max-w-7xl mx-auto">
      {/* ── Header / breadcrumb ─────────────────────────────────── */}
      <header className="space-y-1">
        <Link
          href={`/drivers/${breadcrumbDriverId}`}
          className="inline-flex items-center gap-1 text-xs text-muted-foreground hover:text-foreground transition-colors"
        >
          <ArrowLeft className="h-3 w-3" />
          {trip.driver_name}&apos;s trips
        </Link>
        <h1 className="text-2xl font-semibold tracking-tight">
          {fmtTripTitle(trip.started_at)}
        </h1>
      </header>

      {/* ── Exclusion bar (banner if excluded, ghost button otherwise) ── */}
      <ExclusionBar
        tripId={trip.trip_id}
        excludedAt={trip.excluded_at}
        exclusionReason={trip.exclusion_reason}
      />

      {/* ── Score + stats ───────────────────────────────────────── */}
      <div className="grid grid-cols-1 lg:grid-cols-[2fr_1fr] gap-6">
        <ScoreHeader score={trip.score} subscores={trip.subscores} />
        <TripStats
          startedAt={trip.started_at}
          endedAt={trip.ended_at}
          distanceKm={trip.distance_km}
          durationSeconds={trip.duration_seconds}
          maxSpeedKmh={trip.max_speed_kmh}
          vehicleClass={trip.vehicle_class}
          counts={trip.counts}
        />
      </div>

      {/* ── Map ─────────────────────────────────────────────────── */}
      <RouteMap polyline={trip.route_polyline} events={trip.events ?? []} />

      {/* ── Event list ──────────────────────────────────────────── */}
      <EventList
        events={trip.events ?? []}
        tripStartedAt={trip.started_at}
      />
    </div>
  );
}

function fmtTripTitle(iso: string): string {
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return "Trip";
  return d.toLocaleString(undefined, {
    weekday: "long",
    day: "2-digit",
    month: "short",
    year: "numeric",
    hour: "2-digit",
    minute: "2-digit",
  });
}
