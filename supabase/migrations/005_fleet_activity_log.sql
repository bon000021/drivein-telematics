-- Migration 005 — Fleet activity log.
-- Run on the LIVE Supabase project. Idempotent (drop + create the
-- policy, create-table-if-not-exists for the table).
--
-- Per-fleet append-only audit log of every state-changing action.
-- Every M5 mutation (driver add/edit/delete, CSV exports, future
-- deletion-request approvals, DriveIn admin cross-fleet reads)
-- writes one row here.
--
-- Read-side: ADMIN-ONLY (decided 2026-05-27). DriveIn support sees
-- the log across every fleet. Fleet managers do NOT see their own
-- fleet's log — if they want to know "who did what", they ask
-- support and we tell them. Trade-off vs the original "peer
-- transparency" design:
--   * Simpler trust story for pilot — DriveIn is the audit authority
--   * Less self-service for fleets (friction OK at 1-3 fleet scale)
--   * No /settings/activity page in the fleet manager UI (moved
--     to DriveIn admin section in M6)
--
-- Write-side: fleet managers + admins can both INSERT — the helper
-- writes audit rows as part of every mutation. Fleet managers
-- writing rows they can never read is fine; the constraint is
-- enforced at write time (actor_user_id = auth.uid()), not at
-- read time.
--
-- The "land before mutation surfaces" sequencing note still holds.

-- ── 1. Table ─────────────────────────────────────────────────────────────
create table if not exists fleet_activity_log (
  id uuid primary key default gen_random_uuid(),
  fleet_id uuid not null references fleets(id) on delete cascade,
  -- Actor — usually a fleet manager; DriveIn admins also write here
  -- when touching a fleet via the admin surface.
  actor_user_id uuid not null references auth.users(id),
  -- Denormalised snapshot. The auth.users row might be deleted
  -- later (offboarded employee) and we still want the log readable.
  actor_email text not null,
  actor_kind text not null
    check (actor_kind in ('fleet_manager','drivein_admin')),
  -- What happened — dotted lowercase namespace (e.g. 'driver.delete',
  -- 'deletion_request.approve', 'trip.csv_export').
  action text not null,
  -- Optional target reference. Kept as text (not uuid) because some
  -- targets are composite (e.g. 'csv:2026-04-01..2026-05-31').
  target_type text,
  target_id text,
  -- Action-specific details. Lets the UI render meaningful summary
  -- lines without joining into possibly-deleted rows.
  metadata jsonb,
  created_at timestamptz not null default now()
);

-- Compound indexes for the two common reads: per-fleet
-- timeline (the /settings/activity page) and per-user activity
-- (future "show me what this manager has been up to" view).
create index if not exists fleet_activity_log_fleet_created_idx
  on fleet_activity_log (fleet_id, created_at desc);
create index if not exists fleet_activity_log_actor_created_idx
  on fleet_activity_log (actor_user_id, created_at desc);

-- ── 2. RLS ───────────────────────────────────────────────────────────────
alter table fleet_activity_log enable row level security;

-- Drop any older "fleet members can read" policy from a previous
-- design — re-runnable migration shouldn't leave a stale read
-- path open after the admin-only switch.
drop policy if exists "fleet members can read their activity log" on fleet_activity_log;

-- READ: DriveIn admins only. Support team is the single read
-- authority across every fleet; fleet managers do NOT see their
-- own log (by design — decided 2026-05-27).
drop policy if exists "admins can read all activity logs" on fleet_activity_log;
create policy "admins can read all activity logs"
  on fleet_activity_log for select
  to authenticated
  using (auth.uid() in (select user_id from drivein_admins));

-- INSERT: any authenticated fleet member can write — required so
-- the audit helper can record a row during the manager's own
-- mutation. The check still pins actor_user_id to auth.uid() so
-- a manager can't forge actions under another user's identity.
-- Anon NEVER writes here.
drop policy if exists "fleet members can append to their activity log" on fleet_activity_log;
create policy "fleet members can append to their activity log"
  on fleet_activity_log for insert
  to authenticated
  with check (
    actor_user_id = auth.uid()
    and fleet_id in (select fleet_id from fleet_users where user_id = auth.uid())
  );

-- No UPDATE / DELETE policies — log is append-only by design.

-- Verify (after running) — as a DriveIn admin user:
--   select * from fleet_activity_log
--   order by created_at desc limit 10;
-- As a non-admin fleet manager: should return zero rows.
