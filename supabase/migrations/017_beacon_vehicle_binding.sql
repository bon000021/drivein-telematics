-- Migration 017 — beacon vehicle binding columns (dormant feature).
--
-- The beacon prototype (feature-flag default OFF; see the beacon spec
-- + lib/beacon/) binds (fleet beacon Major, vehicle beacon Minor) to a
-- trip at start. Landing the columns BEFORE any pilot activates
-- beacons means the very first attributed trip uploads cleanly — no
-- schema migration mid-pilot, no vehicle-unattributable historical
-- trips (beacon spec, WHY #6).
--
-- The phone includes `beacon_fleet_id` / `beacon_vehicle_id` in the
-- upload payload ONLY when a beacon was actually bound; PostgREST
-- rejects unknown columns, so RUN THIS BEFORE ENABLING THE BEACON
-- TOGGLE on any device, or bound-trip uploads will 400 into the retry
-- queue until it's applied. With the toggle off (all current users)
-- payloads never carry the keys and nothing changes.
--
-- Nullable by design — null = trip recorded without beacon
-- attribution, which is every trip today.
--
-- NB: beacon_vehicle_id is the iBeacon Minor (an integer the fleet
-- assigns per vehicle), NOT a foreign key. A vehicles table mapping
-- Minor → registration/make/model is future pilot work.
--
-- Idempotent.

alter table trips
  add column if not exists beacon_fleet_id integer,
  add column if not exists beacon_vehicle_id integer;

-- Verify:
--   select count(*) from trips where beacon_vehicle_id is not null; -- 0 today
