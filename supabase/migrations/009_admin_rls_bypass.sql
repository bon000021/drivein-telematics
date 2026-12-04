-- Migration 009 — admin SELECT-anywhere policies.
--
-- DriveIn admins need to read across every fleet (cross-fleet
-- overview + per-fleet drill-down + analytics in M6). Instead of
-- mutating every existing fleet-member policy, we add SEPARATE
-- admin policies. Postgres ORs multiple policies on the same
-- operation together — so a row is visible if EITHER the
-- fleet-member policy passes OR the admin policy passes.
--
-- Tables that need admin-read bypass:
--   * fleets
--   * drivers (no soft-delete filter at this layer — admin sees
--              everything, individual queries can filter)
--   * trips
--   * fleet_users (to know which managers belong to which fleets)
--
-- Already admin-scoped or self-only and not touched here:
--   * fleet_activity_log (admin-only by design since 005)
--   * drivein_admins (self-only — admins can already see their
--                     own row, that's enough)
--
-- Idempotent.

-- fleets
drop policy if exists "admins can read all fleets" on fleets;
create policy "admins can read all fleets"
  on fleets for select
  to authenticated
  using (auth.uid() in (select user_id from drivein_admins));

-- drivers (active + soft-deleted; queries can filter)
drop policy if exists "admins can read all drivers" on drivers;
create policy "admins can read all drivers"
  on drivers for select
  to authenticated
  using (auth.uid() in (select user_id from drivein_admins));

-- trips
drop policy if exists "admins can read all trips" on trips;
create policy "admins can read all trips"
  on trips for select
  to authenticated
  using (auth.uid() in (select user_id from drivein_admins));

-- fleet_users (so admin can see who manages what)
drop policy if exists "admins can read all fleet_users" on fleet_users;
create policy "admins can read all fleet_users"
  on fleet_users for select
  to authenticated
  using (auth.uid() in (select user_id from drivein_admins));

-- Verify (as a drivein_admin user):
--   select id, name from fleets;            -- returns every fleet
--   select count(*) from drivers;           -- includes soft-deleted
--   select count(*) from trips;             -- every fleet's trips
-- As a non-admin fleet manager:
--   select id, name from fleets;            -- returns only their fleet
