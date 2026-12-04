-- Migration 012 — active_trips heartbeat table.
--
-- Surfaces in-progress trips to fleet managers and admins, so they can
-- see which drivers are currently on the road, how long they've been
-- driving, and how far they've gone. Phone POSTs an UPSERT every ~30s
-- during a trip and DELETEs the row on trip end.
--
-- Shape: one row per active driver (driver_id PRIMARY KEY) — a driver
-- can only be on one trip at a time, so we don't need a separate
-- trip-instance id. UPSERT is keyed on driver_id, so a stuck row from
-- a prior trip naturally gets overwritten when the next trip starts.
--
-- Cleanup posture:
-- - Cleanest path: phone DELETEs the row in TripEngine.stop().
-- - If the phone dies / crashes mid-trip, the row persists. Dashboard
--   query filters out rows where `last_heartbeat_at < now() - 5 min`
--   so stale rows don't appear as "active." A future scheduled
--   Edge Function can purge them; for the pilot, accepted leakage.
--
-- Idempotent.

create table if not exists active_trips (
  -- One active trip per driver. Re-starting overwrites the prior row.
  driver_id  uuid primary key references drivers(id) on delete cascade,
  fleet_id   uuid not null references fleets(id) on delete cascade,
  started_at timestamptz not null,
  -- Phone-reported distance accumulator at the time of the heartbeat.
  -- Not authoritative — used for display only. The final trip row in
  -- `trips` carries the canonical value.
  distance_km numeric,
  -- Last known position so the dashboard can optionally show a pin
  -- later. Currently only the text banner consumes it.
  last_lat   double precision,
  last_lng   double precision,
  last_heartbeat_at timestamptz not null default now()
);

-- Sorted-by-fleet scan: dashboard queries "active trips in my fleet,
-- sorted by who's been driving longest" — index on (fleet_id, started_at).
create index if not exists active_trips_fleet_started_idx
  on active_trips (fleet_id, started_at);

alter table active_trips enable row level security;

-- ── INSERT / UPSERT (UPSERT = INSERT with on-conflict-do-update) ────
-- Phone uses the anon key — same posture as `trips` and `pending_uploads`.
-- FK constraints prevent bogus driver/fleet refs; read-side RLS keeps
-- cross-fleet rows out of unauthorised viewers. Per-driver JWT (Auth
-- Option c) would tighten this; deferred.
drop policy if exists "anyone can insert an active trip" on active_trips;
create policy "anyone can insert an active trip"
  on active_trips for insert
  to anon, authenticated
  with check (true);

-- UPSERT needs UPDATE too. Same posture as INSERT.
drop policy if exists "anyone can update an active trip" on active_trips;
create policy "anyone can update an active trip"
  on active_trips for update
  to anon, authenticated
  using (true)
  with check (true);

-- DELETE on trip end — same posture (phone calls from anon).
drop policy if exists "anyone can delete an active trip" on active_trips;
create policy "anyone can delete an active trip"
  on active_trips for delete
  to anon, authenticated
  using (true);

-- ── SELECT ─────────────────────────────────────────────────────────
-- Fleet members see active trips for fleets they belong to.
drop policy if exists "fleet members can read active trips" on active_trips;
create policy "fleet members can read active trips"
  on active_trips for select
  to authenticated
  using (
    fleet_id in (select fleet_id from fleet_users where user_id = auth.uid())
  );

-- Admins see all (same OR-policy pattern as migration 009).
drop policy if exists "admins can read all active trips" on active_trips;
create policy "admins can read all active trips"
  on active_trips for select
  to authenticated
  using (auth.uid() in (select user_id from drivein_admins));

-- Verify:
--   insert into active_trips (driver_id, fleet_id, started_at)
--     values ('<driver-uuid>', '<fleet-uuid>', now())
--     on conflict (driver_id) do update
--       set last_heartbeat_at = excluded.last_heartbeat_at,
--           distance_km = excluded.distance_km;
--   select * from active_trips
--     where last_heartbeat_at > now() - interval '5 minutes';
