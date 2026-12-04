-- DriveIn fleet pipeline — Row-Level Security policies.
-- Run AFTER schema.sql. See supabase/SETUP.md for ordering.
--
-- Mental model:
--   * "anon" role  = unauthenticated requests (the phone app, using
--                    the anon key). Allowed to INSERT trips, nothing else.
--   * "authenticated" role = signed-in dashboard user (fleet manager,
--                    via Supabase Auth email magic link). Allowed to
--                    SELECT rows for fleets they're mapped to via
--                    fleet_users. No INSERT/UPDATE/DELETE from the
--                    dashboard side — those are admin operations done
--                    via the service-role key (you, in SQL Editor).
--   * "service_role" = your developer key; bypasses ALL RLS. Used for
--                    seeding, support, ad-hoc analytics. NEVER ship to
--                    a client.
--
-- Idempotent: drop policies before recreating so the script is safe
-- to re-run during dev.

-- ── 1. Enable RLS on every table ────────────────────────────────────────
alter table fleets              enable row level security;
alter table drivers             enable row level security;
alter table trips               enable row level security;
alter table fleet_users         enable row level security;
alter table drivein_admins      enable row level security;
alter table fleet_activity_log  enable row level security;

-- ── 2. fleets ───────────────────────────────────────────────────────────
-- Fleet members can SEE their own fleet's row (the dashboard renders
-- the fleet name in the header). No client-facing writes — fleets are
-- created by us via service role.
drop policy if exists "fleet members can read their fleet" on fleets;
create policy "fleet members can read their fleet"
  on fleets for select
  to authenticated
  using (
    id in (select fleet_id from fleet_users where user_id = auth.uid())
  );

-- Admin bypass: DriveIn admins read every fleet. Added migration 009.
drop policy if exists "admins can read all fleets" on fleets;
create policy "admins can read all fleets"
  on fleets for select
  to authenticated
  using (auth.uid() in (select user_id from drivein_admins));

-- ── 3. drivers ──────────────────────────────────────────────────────────
-- Fleet managers can SEE / ADD / EDIT / DELETE drivers in fleets
-- they're mapped to via fleet_users. Migration 006 (2026-05-27)
-- added the INSERT/UPDATE/DELETE policies when M5's driver
-- management UI started letting managers do this themselves.
drop policy if exists "fleet members can read their drivers" on drivers;
create policy "fleet members can read their drivers"
  on drivers for select
  to authenticated
  using (
    fleet_id in (select fleet_id from fleet_users where user_id = auth.uid())
  );

drop policy if exists "fleet members can add drivers" on drivers;
create policy "fleet members can add drivers"
  on drivers for insert
  to authenticated
  with check (
    fleet_id in (select fleet_id from fleet_users where user_id = auth.uid())
  );

drop policy if exists "fleet members can update their drivers" on drivers;
create policy "fleet members can update their drivers"
  on drivers for update
  to authenticated
  using (
    fleet_id in (select fleet_id from fleet_users where user_id = auth.uid())
  )
  with check (
    fleet_id in (select fleet_id from fleet_users where user_id = auth.uid())
  );

drop policy if exists "fleet members can delete their drivers" on drivers;
create policy "fleet members can delete their drivers"
  on drivers for delete
  to authenticated
  using (
    fleet_id in (select fleet_id from fleet_users where user_id = auth.uid())
  );

-- Admin bypass: DriveIn admins read every driver (active +
-- soft-deleted) across every fleet. Added migration 009.
drop policy if exists "admins can read all drivers" on drivers;
create policy "admins can read all drivers"
  on drivers for select
  to authenticated
  using (auth.uid() in (select user_id from drivein_admins));

-- ── 4. trips ────────────────────────────────────────────────────────────
-- INSERT from anon (the phone app). `with check (true)` means we
-- accept any insert where the foreign keys resolve — driver_id must
-- be a real driver, fleet_id a real fleet. That's enough for the
-- pilot: even a malicious actor with the anon key can only spam rows
-- against fleets and drivers that already exist, and read-side RLS
-- means their spam is invisible to legitimate dashboards.
--
-- When we move to per-driver JWT auth (option (c)), tighten this to:
--   with check (
--     driver_id = (auth.jwt() ->> 'driver_id')::uuid
--     and fleet_id = (auth.jwt() ->> 'fleet_id')::uuid
--   )
drop policy if exists "phone can insert trips" on trips;
create policy "phone can insert trips"
  on trips for insert
  to anon
  with check (true);

-- SELECT from authenticated fleet members — the dashboard's main
-- read query. The join through fleet_users naturally handles
-- multi-fleet managers (returns the union).
drop policy if exists "fleet members can read their trips" on trips;
create policy "fleet members can read their trips"
  on trips for select
  to authenticated
  using (
    fleet_id in (select fleet_id from fleet_users where user_id = auth.uid())
  );

-- Admin bypass: DriveIn admins read every trip. Added migration 009.
drop policy if exists "admins can read all trips" on trips;
create policy "admins can read all trips"
  on trips for select
  to authenticated
  using (auth.uid() in (select user_id from drivein_admins));

-- No UPDATE / DELETE policies — uploaded trips are immutable from
-- both the phone and dashboard side. Corrections go through service
-- role (you, in SQL Editor) which bypasses RLS.

-- ── 5. fleet_users ──────────────────────────────────────────────────────
-- Each user can read their own fleet mappings (used by the dashboard
-- to figure out which fleet's data to show after login). No writes —
-- mappings are created by us when a manager is invited.
drop policy if exists "users can read their own mappings" on fleet_users;
create policy "users can read their own mappings"
  on fleet_users for select
  to authenticated
  using (user_id = auth.uid());

-- Admin bypass: DriveIn admins read every mapping (who manages
-- which fleet). Added migration 009.
drop policy if exists "admins can read all fleet_users" on fleet_users;
create policy "admins can read all fleet_users"
  on fleet_users for select
  to authenticated
  using (auth.uid() in (select user_id from drivein_admins));

-- ── 6. drivein_admins ───────────────────────────────────────────────────
-- Each user can read only their own admin row — used by the
-- dashboard's loadViewer() helper to test admin status without
-- leaking the full admin roster to non-admins.
drop policy if exists "users can read their own admin row" on drivein_admins;
create policy "users can read their own admin row"
  on drivein_admins for select
  to authenticated
  using (user_id = auth.uid());

-- ── 7. fleet_activity_log ───────────────────────────────────────────────
-- Read: DriveIn admins ONLY. Support team is the audit authority
-- across every fleet (decided 2026-05-27). Fleet managers do not
-- see their own log; if they need to know "who did X", they ask
-- DriveIn support. Trade-off vs the originally-planned peer-
-- transparency model: less self-service for fleets, simpler trust
-- story for pilot scale.
drop policy if exists "fleet members can read their activity log" on fleet_activity_log;
drop policy if exists "admins can read all activity logs" on fleet_activity_log;
create policy "admins can read all activity logs"
  on fleet_activity_log for select
  to authenticated
  using (auth.uid() in (select user_id from drivein_admins));

-- Insert: any authenticated fleet member can write, but only as
-- themselves (actor_user_id = auth.uid()) and only into a fleet
-- they belong to. Required so the lib/audit.ts helper can record
-- a row inside the manager's own mutation transaction. The fact
-- that a fleet manager writes rows they can never read is fine —
-- the constraint is enforced at write time, not read time.
drop policy if exists "fleet members can append to their activity log" on fleet_activity_log;
create policy "fleet members can append to their activity log"
  on fleet_activity_log for insert
  to authenticated
  with check (
    actor_user_id = auth.uid()
    and fleet_id in (select fleet_id from fleet_users where user_id = auth.uid())
  );

-- No UPDATE / DELETE — append-only.
