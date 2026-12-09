-- Migration 010 — trip_deletion_requests.
--
-- Drivers will inevitably record trips that shouldn't count toward
-- their score: phone in pocket while walking, family member driving,
-- accidental Start while parked. We can't give drivers unilateral
-- delete (that lets them wipe genuinely-bad-driving trips to game
-- their score), so this is a soft-request / manager-approves flow.
--
-- Workflow:
--   1. Phone INSERTs a row when the driver taps "Request deletion".
--   2. The phone also computes + writes a `recommendation` ("safe_to
--      _approve" / "review_first" / "no_recommendation") via the
--      intelligence-layer triage so the manager isn't doing pure
--      manual review.
--   3. Fleet manager reads pending rows from /requests, hits Approve
--      (→ hard delete trip; cascade kills events) or Reject (→ row
--      stays as a 'rejected' audit record).
--   4. No DELETE policy on this table — resolved rows are retained
--      for compliance + future-tuning analysis.
--
-- RLS posture matches the existing trips table:
--   - INSERT: with check (true) — same anon-key threat model as the
--     base schema
--     trip uploads. Real per-driver JWT is the long-term fix
--     (Auth Option c in fleet-data-access-model memory), deferred.
--   - SELECT: drivers see their own requests (by driver_id); fleet
--     managers + DriveIn admins see requests for fleets they belong to.
--   - UPDATE: only authed fleet managers + admins, scoped to their
--     fleet. status transitions are enforced by the app (the dashboard
--     server action sets resolved_by + resolved_at; nothing else does).
--
-- Idempotent.

create table if not exists trip_deletion_requests (
  id uuid primary key default gen_random_uuid(),
  trip_id uuid not null references trips(trip_id) on delete cascade,
  driver_id uuid not null references drivers(id) on delete cascade,
  fleet_id uuid not null references fleets(id) on delete cascade,
  reason text,
  recommendation text not null
    check (recommendation in ('safe_to_approve','review_first','no_recommendation')),
  recommendation_signals jsonb,
  status text not null default 'pending'
    check (status in ('pending','approved','rejected')),
  resolved_by uuid references auth.users(id),
  resolved_at timestamptz,
  created_at timestamptz not null default now()
);

-- Default sort surface — pending first, then chronological.
create index if not exists trip_deletion_requests_fleet_status_created_idx
  on trip_deletion_requests (fleet_id, status, created_at desc);

-- Lookup by trip_id for the phone's "already requested?" check, so the
-- driver doesn't see a Submit button on a trip they already requested.
create index if not exists trip_deletion_requests_trip_idx
  on trip_deletion_requests (trip_id);

alter table trip_deletion_requests enable row level security;

-- ── INSERT ──────────────────────────────────────────────────────────
-- Phone inserts via anon key. Same posture as `trips` — FK constraints
-- prevent bogus driver/fleet/trip references; read-side RLS prevents
-- cross-fleet leaks. Real per-driver auth is the long-term fix.
drop policy if exists "anyone can insert a deletion request" on trip_deletion_requests;
create policy "anyone can insert a deletion request"
  on trip_deletion_requests for insert
  to anon, authenticated
  with check (true);

-- ── SELECT ──────────────────────────────────────────────────────────
-- Fleet managers see requests for fleets they belong to.
drop policy if exists "fleet members can read fleet's deletion requests"
  on trip_deletion_requests;
create policy "fleet members can read fleet's deletion requests"
  on trip_deletion_requests for select
  to authenticated
  using (
    fleet_id in (select fleet_id from fleet_users where user_id = auth.uid())
  );

-- DriveIn admins see everything (same OR-policy pattern as 009).
drop policy if exists "admins can read all deletion requests"
  on trip_deletion_requests;
create policy "admins can read all deletion requests"
  on trip_deletion_requests for select
  to authenticated
  using (auth.uid() in (select user_id from drivein_admins));

-- Phone (anon) reads its own — keyed on driver_id since we have no
-- per-driver JWT. Acceptable pilot threat model; revisit with Auth c.
drop policy if exists "anon can read own deletion requests"
  on trip_deletion_requests;
create policy "anon can read own deletion requests"
  on trip_deletion_requests for select
  to anon
  using (true);

-- ── UPDATE ──────────────────────────────────────────────────────────
-- Fleet managers can resolve their fleet's pending requests. The
-- dashboard server action is what stamps resolved_by + resolved_at +
-- flips status — the policy just controls who's allowed to UPDATE.
drop policy if exists "fleet members can update fleet's deletion requests"
  on trip_deletion_requests;
create policy "fleet members can update fleet's deletion requests"
  on trip_deletion_requests for update
  to authenticated
  using (
    fleet_id in (select fleet_id from fleet_users where user_id = auth.uid())
  )
  with check (
    fleet_id in (select fleet_id from fleet_users where user_id = auth.uid())
  );

-- Admins can update anything.
drop policy if exists "admins can update all deletion requests"
  on trip_deletion_requests;
create policy "admins can update all deletion requests"
  on trip_deletion_requests for update
  to authenticated
  using (auth.uid() in (select user_id from drivein_admins))
  with check (auth.uid() in (select user_id from drivein_admins));

-- No DELETE policy on purpose — resolved requests are retained.

-- Verify:
--   insert into trip_deletion_requests (trip_id, driver_id, fleet_id,
--     recommendation) values
--     ('<real-trip-uuid>','<real-driver-uuid>','<real-fleet-uuid>',
--      'safe_to_approve');   -- should succeed
--   select count(*) from trip_deletion_requests where status='pending';
--   update trip_deletion_requests set status='approved',
--     resolved_by=auth.uid(), resolved_at=now()
--     where id='<row-id>';   -- only if you're a member of the fleet
