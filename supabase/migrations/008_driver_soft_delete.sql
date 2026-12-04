-- Migration 008 — soft-delete for drivers.
-- Decided 2026-05-27 during A2 review: deleting a driver shouldn't
-- destroy their trip data (compliance, insurance investigations,
-- year-over-year analytics, re-joining drivers all want it
-- preserved).
--
-- Adds `deleted_at timestamptz` to drivers (null = active).
-- "Delete" in the dashboard becomes an UPDATE setting deleted_at,
-- not a DELETE. The on-delete-cascade FK from trips stays as a
-- belt-and-suspenders for the rare hard-delete case (admin SQL
-- editor) — but the dashboard never hits that path.
--
-- The fleet_overview_drivers view is recreated with a
-- `where d.deleted_at is null` filter so the Overview page
-- naturally hides deactivated drivers.
--
-- Idempotent.

-- ── 1. New column ───────────────────────────────────────────────────────
alter table drivers
  add column if not exists deleted_at timestamptz;

-- Partial index for the common "active drivers" scan.
create index if not exists drivers_active_fleet_idx
  on drivers (fleet_id)
  where deleted_at is null;

-- ── 2. Recreate the overview view with the deleted_at filter ────────────
-- Views can't be ALTERed in place when columns change semantics —
-- drop + recreate (security_invoker reapplied).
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
  )::int            as trips_7d,
  avg(t.score) filter (
    where t.started_at >= now() - interval '7 days'
  )                 as avg_score_7d,
  avg(t.score) filter (
    where t.started_at >= now() - interval '14 days'
      and t.started_at <  now() - interval '7 days'
  )                 as avg_score_prev_7d,
  max(t.ended_at)   as last_active_at
from drivers d
left join trips t
  on t.driver_id = d.id
where d.deleted_at is null
group by d.id, d.fleet_id, d.name, d.vehicle_class;

-- Verify:
--   select count(*) filter (where deleted_at is null) as active,
--          count(*) filter (where deleted_at is not null) as deactivated
--   from drivers;
