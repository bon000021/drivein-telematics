-- Migration 004 — Fleet Overview aggregated view.
-- Run on the LIVE Supabase project. Safe to re-run (drop + create).
--
-- One row per driver in a fleet, with rolling 7-day aggregates:
--   * trips_7d           how many trips ended in the last 7 days
--   * avg_score_7d       mean score across those trips
--   * avg_score_prev_7d  mean score for the previous 7-day window
--                        (the dashboard subtracts the two to draw
--                        the trend arrow)
--   * last_active_at     most recent trip end timestamp
--
-- security_invoker = on so the view inherits the CALLER's RLS rather
-- than running as the view owner. With it off, a logged-in fleet
-- manager would see every fleet's drivers via the view, blowing past
-- the read policy on `drivers`. Postgres 15+ feature; Supabase is on
-- a newer Postgres so this works.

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
group by d.id, d.fleet_id, d.name, d.vehicle_class;

-- Verify (after running):
--   select * from fleet_overview_drivers
--   where fleet_id = '00000000-0000-0000-0000-000000000001';
-- Should return one row per driver in that fleet, with stats
-- computed against the rolling 7-day window.
