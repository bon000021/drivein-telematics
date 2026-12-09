-- DriveIn fleet pipeline — initial seed.
-- Run AFTER schema.sql and policies.sql. See supabase/SETUP.md.
--
-- This creates the ONE fleet and ONE driver that match the prefs
-- already set on your test phone, so the existing app keeps uploading
-- without any reconfiguration.
--
-- BEFORE RUNNING:
--   1. Open the app → Profile → Beta Testing → "Fleet Upload (dev)" tile
--   2. Copy the `driver_id` UUID shown there
--   3. Replace <PASTE_YOUR_DRIVER_ID_HERE> below
--   4. Run this whole file in the Supabase SQL Editor
--
-- Re-running is safe — `on conflict do nothing` skips rows that
-- already exist. If you want to start fresh, run:
--   delete from fleets where id = '00000000-0000-0000-0000-000000000001';
-- which cascades to drivers and trips for that fleet.

-- ── 1. Your beta fleet ──────────────────────────────────────────────────
-- Fixed UUID matches the placeholder you pasted into the Beta Testing
-- tile during upload verification. Hardcoded so re-runs are stable.
insert into fleets (id, name)
values ('00000000-0000-0000-0000-000000000001', 'DriveIn Beta Fleet')
on conflict (id) do nothing;

-- ── 2. Your driver row ──────────────────────────────────────────────────
-- driver_id must MATCH what the app generated on first launch. The app
-- mints a per-install UUID via uuid.v4() and stores it in
-- SharedPreferences (kDriverIdPref). Grab it from the Beta Testing tile.
insert into drivers (id, fleet_id, name)
values (
  '<PASTE_YOUR_DRIVER_ID_HERE>',
  '00000000-0000-0000-0000-000000000001',
  'Demo Driver'
)
on conflict (id) do nothing;

-- ── 3. (Optional) Map yourself as a fleet manager ───────────────────────
-- Lets you log into the dashboard later and see this fleet. Requires
-- you to first sign up in Supabase Auth (Authentication → Users →
-- "Invite user" with your email, then click the magic link). Then
-- come back here, replace <YOUR_AUTH_USER_ID> with the uuid shown in
-- Authentication → Users → your row, and uncomment.
--
-- insert into fleet_users (user_id, fleet_id, role)
-- values (
--   '<YOUR_AUTH_USER_ID>',
--   '00000000-0000-0000-0000-000000000001',
--   'manager'
-- )
-- on conflict (user_id, fleet_id) do nothing;
