-- Migration 014 — harden join-code helper functions.
--
-- Migration 013 added `SET search_path = public` to the publicly
-- callable `resolve_fleet_join_code` RPC but forgot to apply the
-- same hardening to the two private helpers it relies on. Supabase's
-- security advisor flagged both as `function_search_path_mutable`.
--
-- These helpers (`_gen_fleet_join_code`, `_fleets_assign_join_code`)
-- are underscore-prefixed and not exposed via PostgREST, but pinning
-- search_path is defensive hygiene anyway — a future actor with
-- write access to a schema in the role's search path could otherwise
-- shadow built-ins and influence what these functions resolve.
--
-- Both functions stay otherwise unchanged. ALTER FUNCTION ... SET
-- search_path pins it without needing to re-declare the body.
--
-- Idempotent (ALTER ... SET is overwriting).

alter function public._gen_fleet_join_code()
  set search_path = public;

alter function public._fleets_assign_join_code()
  set search_path = public;

-- Verify (search_path should appear in the proconfig column):
--   select proname, proconfig
--   from pg_proc
--   where proname in ('_gen_fleet_join_code',
--                     '_fleets_assign_join_code',
--                     'resolve_fleet_join_code');
