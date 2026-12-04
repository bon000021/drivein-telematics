-- Migration 003 — DriveIn admin roster.
-- Run this on the LIVE Supabase project AFTER inviting yourself
-- via Authentication → Users → Invite (you need an `auth.users`
-- row to reference).
--
-- The dashboard's app layout checks this table to decide whether
-- to show the Admin nav section and grant cross-fleet read access.
--
-- Idempotent: uses `create table if not exists` + `do $$ ... $$` for
-- the policy.

-- ── 1. The table ────────────────────────────────────────────────────────
create table if not exists drivein_admins (
  user_id uuid primary key references auth.users(id) on delete cascade,
  created_at timestamptz not null default now()
);

-- ── 2. RLS — each user can read only their own row ─────────────────────
-- Lets the dashboard's loadViewer() helper do a single `select
-- where user_id = auth.uid()` to test admin status. Doesn't leak
-- the membership of other admins to non-admins.
alter table drivein_admins enable row level security;

drop policy if exists "users can read their own admin row" on drivein_admins;
create policy "users can read their own admin row"
  on drivein_admins for select
  to authenticated
  using (user_id = auth.uid());

-- ── 3. Insert yourself ─────────────────────────────────────────────────
-- Replace <YOUR_AUTH_USER_ID> with the uuid from
-- Authentication → Users → click your row → User UID. Then run.
--
-- insert into drivein_admins (user_id)
-- values ('<YOUR_AUTH_USER_ID>')
-- on conflict (user_id) do nothing;
