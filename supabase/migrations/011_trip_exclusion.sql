-- Migration 011 — manager-controlled trip exclusion.
--
-- Sits alongside the driver-request-approve flow from 010, not as a
-- replacement: the manager can unilaterally exclude any trip from
-- scoring (e.g., they know a family member was driving that day, no
-- driver request needed). The dashboard surfaces both — pending
-- driver requests on /requests, and an "Excluded trips" section on
-- the driver detail page where the manager can review + restore.
--
-- Soft state — exclusion is reversible. Excluded trips stay in the
-- DB and on the per-trip detail page (so audits can verify what
-- happened) but they're filtered out of leaderboards, averages, and
-- the fleet_overview_drivers view.
--
-- Approving a driver-deletion-request (010 flow) HARD-deletes the
-- trip; an exclusion just marks it. Different verbs, different
-- intentions: "this driver wants it gone forever" vs "this doesn't
-- count for scoring purposes."
--
-- Idempotent.

-- ── 1. New columns on trips ─────────────────────────────────────────
alter table trips
  add column if not exists excluded_at timestamptz,
  add column if not exists excluded_by uuid references auth.users(id),
  add column if not exists exclusion_reason text;

-- Partial index for "active (non-excluded) trips" — the dominant
-- access pattern (leaderboards, averages, recent trips strip all
-- want non-excluded). Excluded trips are surveyed only when the
-- manager opens the Excluded section explicitly.
create index if not exists trips_active_driver_started_idx
  on trips (driver_id, started_at desc)
  where excluded_at is null;

-- ── 2. Recreate the overview view filtering out excluded trips ──────
-- Stacks on top of the deleted_at filter from 008.
drop view if exists fleet_overview_drivers;

create view fleet_overview_drivers
with (security_invoker = on)
as
select
  d.id              as driver_id,
  d.fleet_id        as fleet_id,
  d.name            as driver_name,
  d.vehicle_class   as vehicle_class,
  count(t.trip_id) filter (
    where t.started_at >= now() - interval '7 days'
      and t.excluded_at is null
  )::int            as trips_7d,
  avg(t.score) filter (
    where t.started_at >= now() - interval '7 days'
      and t.excluded_at is null
  )                 as avg_score_7d,
  avg(t.score) filter (
    where t.started_at >= now() - interval '14 days'
      and t.started_at <  now() - interval '7 days'
      and t.excluded_at is null
  )                 as avg_score_prev_7d,
  max(t.ended_at) filter (where t.excluded_at is null)
                    as last_active_at
from drivers d
left join trips t
  on t.driver_id = d.id
where d.deleted_at is null
group by d.id, d.fleet_id, d.name, d.vehicle_class;

-- ── 3. RLS: fleet members can UPDATE trips in their fleet ───────────
-- The Part 2 trips table only had SELECT + INSERT policies. We need
-- UPDATE for the exclude / un-exclude toggle. Scope: only the
-- specific columns the dashboard manages — RLS itself can't restrict
-- columns, so we rely on the dashboard server action to only touch
-- excluded_at / excluded_by / exclusion_reason.
drop policy if exists "fleet members can update fleet's trips" on trips;
create policy "fleet members can update fleet's trips"
  on trips for update
  to authenticated
  using (
    fleet_id in (select fleet_id from fleet_users where user_id = auth.uid())
  )
  with check (
    fleet_id in (select fleet_id from fleet_users where user_id = auth.uid())
  );

-- Admins can update any trip.
drop policy if exists "admins can update all trips" on trips;
create policy "admins can update all trips"
  on trips for update
  to authenticated
  using (auth.uid() in (select user_id from drivein_admins))
  with check (auth.uid() in (select user_id from drivein_admins));

-- Verify:
--   select count(*) filter (where excluded_at is null) as active,
--          count(*) filter (where excluded_at is not null) as excluded
--   from trips;
--   -- as a fleet manager:
--   update trips set excluded_at = now(), excluded_by = auth.uid(),
--     exclusion_reason = 'family member driving'
--     where trip_id = '<some-trip-uuid>';
