-- DriveIn fleet pipeline — Part 2 schema.
-- Run this in the Supabase SQL Editor on a fresh project.
-- See supabase/SETUP.md for the click-by-click guide.
--
-- Idempotent-ish: drops the verification `trips` table from Part 1 if
-- it exists, then creates everything fresh. Safe to re-run during dev.
-- DO NOT re-run on a production project — `drop table cascade` wipes
-- real data.

-- ── Cleanup: Part 1's verification table (no real data) ──────────────────
drop table if exists trips cascade;

-- ── 1. fleets ────────────────────────────────────────────────────────────
-- Each fleet is one tenant. Fleet IDs are UUIDs so we can mint them
-- client-side later (join codes, QR onboarding) without a roundtrip.
create table if not exists fleets (
  id uuid primary key default gen_random_uuid(),
  name text not null,
  created_at timestamptz not null default now()
);

-- ── 2. drivers ───────────────────────────────────────────────────────────
-- A driver belongs to exactly one fleet at a time. on delete cascade so
-- deleting a fleet cleans up its drivers (and via the next table, their
-- trips) — pilot-scale convenience; real multi-fleet drivers come later.
create table if not exists drivers (
  id uuid primary key default gen_random_uuid(),
  fleet_id uuid not null references fleets(id) on delete cascade,
  name text not null,
  -- Primary contact. Required at the dashboard-form / server-action
  -- level (validated 2026-05-27). Column stays nullable in the
  -- schema so old seeded rows aren't invalidated — tighten to
  -- NOT NULL in a future migration once every active row has a
  -- value.
  phone text,
  -- Secondary optional contact, added in migration 007. Used for
  -- future workflows: digest emails, delete-my-data confirmations,
  -- notifications when a trip is auto-classified for deletion.
  email text,
  -- Per-driver vehicle class. Drives which ScoringConfig profile the
  -- phone app uses for harsh-event thresholds, speed limits, etc. See
  -- lib/core/scoring.dart for the profile definitions. Adding a new
  -- class: add an enum value here, add a profile in scoring.dart, add
  -- the selector option in beta_testing_screen.dart.
  vehicle_class text not null default 'car'
    check (vehicle_class in ('car','auto_rickshaw','school_van','bus')),
  created_at timestamptz not null default now(),
  -- Soft-delete (added in migration 008). null = active driver.
  -- The dashboard's deleteDriver action sets this to now() rather
  -- than hard-deleting, so trip history stays linked. on-delete-
  -- cascade FK from trips remains for the hard-delete case (admin
  -- SQL editor), but the dashboard never hits that path.
  deleted_at timestamptz
);

create index if not exists drivers_fleet_id_idx on drivers (fleet_id);
create index if not exists drivers_active_fleet_idx
  on drivers (fleet_id) where deleted_at is null;

-- ── 3. trips ─────────────────────────────────────────────────────────────
-- The load-bearing table — every uploaded trip-summary row lives here.
-- Column names match the JSON keys emitted by buildTripPayload() in
-- lib/services/upload/trip_payload.dart, so PostgREST inserts the
-- payload directly. `trip_id` is intentionally kept as the PK column
-- name (not `id`) so we don't have to ship a coordinated phone update
-- just for a rename.
--
-- Both driver_id AND fleet_id are stored even though fleet_id is
-- derivable via drivers — denormalised on purpose so RLS policies and
-- dashboard queries stay one-liners and don't need a join.
create table if not exists trips (
  trip_id uuid primary key,
  driver_id uuid not null references drivers(id) on delete cascade,
  fleet_id uuid not null references fleets(id) on delete cascade,
  started_at timestamptz not null,
  ended_at timestamptz not null,
  score int not null,
  distance_km double precision,
  duration_seconds int,
  max_speed_kmh double precision,
  subscores jsonb,
  counts jsonb,
  -- Per-event detail for the dashboard's per-trip map (harsh-event
  -- pins, list view). Sparse array of {at, lat, lng, type, severity,
  -- speed_kmh, kept}. JSONB rather than a separate trip_events table
  -- to keep RLS one-liners and avoid an extra round-trip; we can
  -- normalise into trip_events past ~50k trips if querying gets
  -- painful. See the matching events block in
  -- lib/services/upload/trip_payload.dart.
  events jsonb,
  -- Google-encoded polyline of the route the driver actually drove.
  -- 1Hz downsample of GPS samples, ~20-40KB per 30min trip. Drawn
  -- as a single line on the dashboard's per-trip map.
  route_polyline text,
  -- Driver's vehicle class at the time of the trip — denormalised so
  -- historical trips don't change interpretation if the driver later
  -- switches classes (e.g., promoted from auto to taxi). Snapshot of
  -- drivers.vehicle_class as it was at trip start.
  vehicle_class text,
  app_version text,
  uploaded_at timestamptz not null default now()
);

-- Indexes the dashboard needs. The (fleet_id, started_at desc) compound
-- is the killer one — "give me this fleet's trips newest-first" is the
-- main query and would scan the whole table without it past a few
-- thousand rows.
create index if not exists trips_fleet_started_idx
  on trips (fleet_id, started_at desc);
create index if not exists trips_driver_started_idx
  on trips (driver_id, started_at desc);

-- ── 4. fleet_users ───────────────────────────────────────────────────────
-- Maps a Supabase Auth user (a fleet manager logged into the dashboard)
-- to the fleet(s) they can see. Composite PK lets one user belong to
-- multiple fleets later without schema changes — useful when a parent
-- company owns several Rapido hubs, or when YOU (the developer) want
-- access to every customer's data for support.
--
-- `role` is plumbing for future tiers (read-only viewer vs full owner).
-- Today everyone is 'manager' and the policies don't branch on it.
create table if not exists fleet_users (
  user_id uuid not null references auth.users(id) on delete cascade,
  fleet_id uuid not null references fleets(id) on delete cascade,
  role text not null default 'manager',
  created_at timestamptz not null default now(),
  primary key (user_id, fleet_id)
);

create index if not exists fleet_users_fleet_idx on fleet_users (fleet_id);

-- ── 5. drivein_admins ───────────────────────────────────────────────────
-- DriveIn staff (developer + future support) who get cross-fleet
-- visibility in the dashboard. Membership is hand-maintained via SQL
-- — there's no UI to add admins and there shouldn't be.
create table if not exists drivein_admins (
  user_id uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);

-- ── 6. fleet_activity_log ───────────────────────────────────────────────
-- Per-fleet append-only audit of every state-changing action by a
-- fleet manager OR DriveIn admin. Lets peer managers see what one
-- another have been doing; lets fleets verify DriveIn's "have it but
-- don't look" posture. Driven from server-side action handlers via
-- the lib/audit.ts helper; never written from anon clients.
create table if not exists fleet_activity_log (
  id uuid primary key default gen_random_uuid(),
  fleet_id uuid not null references fleets(id) on delete cascade,
  actor_user_id uuid not null references auth.users(id),
  actor_email text not null,
  actor_kind text not null
    check (actor_kind in ('fleet_manager','drivein_admin')),
  action text not null,
  target_type text,
  target_id text,
  metadata jsonb,
  created_at timestamptz not null default now()
);
create index if not exists fleet_activity_log_fleet_created_idx
  on fleet_activity_log (fleet_id, created_at desc);
create index if not exists fleet_activity_log_actor_created_idx
  on fleet_activity_log (actor_user_id, created_at desc);
