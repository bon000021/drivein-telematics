-- Migration 015 — close the anon read hole on trip_deletion_requests.
--
-- Migration 010 shipped a policy intended as "drivers can read their
-- own requests' status":
--
--   create policy "anon can read own deletion requests"
--     on trip_deletion_requests for select
--     to anon using (true);
--
-- The USING (true) made it "ANYONE holding the anon key can read ALL
-- deletion requests" — driver ids, fleet ids, and free-text reasons
-- (PII). The anon key ships inside every APK and is extractable by
-- design, so this was an unauthenticated read of real user data.
--
-- Flagged by the 2026-07-05 pre-Play security audit. Nothing consumes
-- this read path today — the phone-side "request deletion" UI is still
-- deferred (see phone-deletion-request TODO), so dropping the policy
-- breaks nothing.
--
-- When the phone-side UI ships, re-add a SCOPED read. Without
-- per-driver auth (Auth Option c), true row scoping isn't possible for
-- anon; the planned interim is a SECURITY DEFINER RPC that takes
-- driver_id and returns only that driver's request statuses — same
-- pattern as resolve_fleet_join_code, and driver_id (a SHA-256-derived
-- UUID) is not guessable at any practical rate.
--
-- Idempotent.

drop policy if exists "anon can read own deletion requests"
  on trip_deletion_requests;

-- Verify (as anon in SQL editor):
--   set role anon;
--   select count(*) from trip_deletion_requests;  -- expect 0 rows/denied
--   reset role;
