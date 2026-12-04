-- Migration 016 — driver self-registration with manager approval.
--
-- Closes the onboarding gap where the phone's device-derived driver_id
-- and the dashboard-created driver row were never linked (every real
-- tester previously needed manual SQL to reconcile them). Now the
-- phone registers ITSELF at fleet-join time: it inserts its own
-- drivers row (derived id, name + phone from the registration screen,
-- the joined fleet) with approval_status = 'pending'. The fleet
-- manager sees the pending driver on the dashboard and approves —
-- or deactivates (the existing soft-delete) to reject.
--
-- Security posture:
--   - anon INSERT is allowed but the WITH CHECK forces
--     approval_status = 'pending' — the DATABASE guarantees a
--     self-registration can never arrive pre-approved, no matter what
--     a tampered client sends.
--   - anon gets NO update/delete on drivers (an attacker with the
--     anon key could otherwise rewrite driver names/phones). Re-join
--     after reinstall uses PostgREST's on-conflict-do-nothing, which
--     only needs INSERT.
--   - Manager-created rows (dashboard, authenticated) default to
--     'approved' — the manager typing a driver in IS the vetting.
--
-- Spam surface: anon can insert junk pending drivers (same accepted
-- Auth-b posture as trips). They're visibly quarantined as Pending on
-- the dashboard; the manager ignores/deactivates them. FK to fleets
-- means junk still needs a valid fleet id or join code.
--
-- Idempotent.

-- ── 1. approval_status column ───────────────────────────────────────
-- Default 'approved' so every existing row (all manager-created or
-- manually reconciled) keeps full status.
alter table drivers
  add column if not exists approval_status text not null default 'approved'
  check (approval_status in ('pending', 'approved'));

-- ── 2. anon self-registration INSERT policy ─────────────────────────
drop policy if exists "phones can self-register pending drivers" on drivers;
create policy "phones can self-register pending drivers"
  on drivers for insert
  to anon
  with check (approval_status = 'pending');

-- Verify:
--   set role anon;
--   insert into drivers (id, fleet_id, name, phone, vehicle_class, approval_status)
--     values (gen_random_uuid(), '<fleet>', 'Test', '9999999999', 'car', 'approved');
--   -- expect: RLS violation (approved not allowed for anon)
--   insert into drivers (id, fleet_id, name, phone, vehicle_class, approval_status)
--     values (gen_random_uuid(), '<fleet>', 'Test', '9999999999', 'car', 'pending');
--   -- expect: success
--   reset role;
