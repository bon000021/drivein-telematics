-- Migration 002 — Part 2.5 schema extensions.
-- Run this on the LIVE Supabase project (do NOT re-run schema.sql —
-- that would drop & recreate trips and wipe your data).
--
-- Adds three columns:
--   * trips.events         jsonb    — harsh-event list with lat/lng for the
--                                    dashboard's per-trip map
--   * trips.route_polyline text     — Google-encoded polyline of the route
--                                    the driver actually drove
--   * trips.vehicle_class  text     — class snapshot at trip time (denormalised
--                                    so historical trips don't change meaning
--                                    if the driver switches classes later)
--   * drivers.vehicle_class text    — source-of-truth class, drives which
--                                    ScoringConfig profile the phone uses
--
-- Idempotent: uses `add column if not exists` so it's safe to re-run.

-- ── drivers.vehicle_class ───────────────────────────────────────────────
-- New column with a check constraint. Default 'car' so existing rows
-- (the seeded demo driver) get a sensible value without an UPDATE.
alter table drivers
  add column if not exists vehicle_class text not null default 'car';

-- Add the check constraint separately so re-runs don't error if the
-- constraint already exists.
do $$
begin
  if not exists (
    select 1 from pg_constraint
    where conname = 'drivers_vehicle_class_check'
  ) then
    alter table drivers
      add constraint drivers_vehicle_class_check
      check (vehicle_class in ('car','auto_rickshaw','school_van','bus'));
  end if;
end $$;

-- ── trips: events / route_polyline / vehicle_class ──────────────────────
alter table trips
  add column if not exists events jsonb;

alter table trips
  add column if not exists route_polyline text;

alter table trips
  add column if not exists vehicle_class text;

-- ── Verify ──────────────────────────────────────────────────────────────
-- After running, run this to confirm the columns landed:
--   select column_name, data_type
--   from information_schema.columns
--   where table_name in ('trips','drivers')
--     and column_name in ('vehicle_class','events','route_polyline');
-- Should return 4 rows.
