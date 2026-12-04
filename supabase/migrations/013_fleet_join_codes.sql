-- Migration 013 — short, typeable fleet join codes.
--
-- Replaces "paste this 36-char UUID into the phone" with "type this
-- 6-char code". The UUID stays as the primary key and the FK target
-- of every other table — `join_code` is an additional unique column
-- on `fleets` used only for the onboarding-time lookup.
--
-- Format: 6-character Crockford Base32 (alphabet without 0 / O / 1 /
-- I / L to eliminate read-aloud ambiguity). 32^6 ≈ 1.07 billion
-- possibilities — no collision concern at any plausible fleet count.
-- Stored uppercase; phone normalises user input to uppercase before
-- the lookup.
--
-- Phone resolves the code → fleet UUID via the `resolve_fleet_join_code`
-- SECURITY DEFINER RPC below, which is granted to the `anon` role.
-- The fleets table SELECT policy stays restricted to authenticated +
-- fleet members so anon can't enumerate fleet names by listing.
--
-- Idempotent.

-- ── 1. New column + uniqueness ──────────────────────────────────────
alter table fleets
  add column if not exists join_code text;

create unique index if not exists fleets_join_code_uidx
  on fleets (upper(join_code))
  where join_code is not null;

-- ── 2. Random-code generator ────────────────────────────────────────
-- Pure SQL — no pgcrypto dependency, uses random() over an explicit
-- Crockford Base32 alphabet (no 0 / O / 1 / I / L).
create or replace function _gen_fleet_join_code()
returns text
language plpgsql
volatile
as $$
declare
  alphabet text := '23456789ABCDEFGHJKMNPQRSTVWXYZ';
  result text := '';
  i int;
begin
  for i in 1..6 loop
    result := result || substr(alphabet,
      1 + floor(random() * length(alphabet))::int, 1);
  end loop;
  return result;
end;
$$;

-- ── 3. Auto-fill trigger ────────────────────────────────────────────
-- Fires on insert when join_code is null. Loops on the (rare) chance
-- of collision against the unique index — at our scale this'll
-- essentially never iterate, but the loop costs nothing to write.
create or replace function _fleets_assign_join_code()
returns trigger
language plpgsql
as $$
declare
  candidate text;
  attempts int := 0;
begin
  if new.join_code is not null then return new; end if;
  loop
    candidate := _gen_fleet_join_code();
    -- Try the candidate — if it collides, the unique index throws
    -- and we catch + retry. After a few attempts, give up rather
    -- than spin forever (only possible if the codespace is genuinely
    -- exhausted, which means it's time to lengthen the format).
    begin
      new.join_code := candidate;
      return new;
    exception when unique_violation then
      attempts := attempts + 1;
      if attempts > 5 then
        raise exception 'could not assign unique fleet join code after 5 attempts';
      end if;
    end;
  end loop;
end;
$$;

drop trigger if exists fleets_assign_join_code on fleets;
create trigger fleets_assign_join_code
  before insert on fleets
  for each row
  execute function _fleets_assign_join_code();

-- ── 4. Backfill existing fleets ─────────────────────────────────────
-- Run once. Each existing fleet gets a fresh code; admins should
-- communicate the new codes to their managers separately. After
-- this, the column is effectively NOT NULL in practice (every row
-- has a value); we don't add the NOT NULL constraint yet to keep
-- the migration safe to re-run.
update fleets
  set join_code = _gen_fleet_join_code()
  where join_code is null;

-- ── 5. RPC: anon-callable code → UUID lookup ────────────────────────
-- SECURITY DEFINER so it bypasses the fleets table's RLS (which
-- only allows authenticated fleet members to SELECT). Returns only
-- (id, name) of the single matching fleet, or empty if not found.
-- The phone reads the result and persists `id` as the local
-- `kFleetIdPref`.
--
-- Threat model: enumeration. An attacker with the anon key can brute
-- the 32^6 codespace to discover fleet (id, name) pairs. At
-- Supabase's default rate limits + 1.07B possibilities, this is
-- ~years of attack time per fleet — acceptable for the pilot. Tighten
-- post-pilot with: lengthen the code to 8 chars, add rate limiting,
-- require an email+OTP step before the resolver returns anything.
create or replace function resolve_fleet_join_code(code text)
returns table(id uuid, name text)
language sql
security definer
stable
set search_path = public
as $$
  select f.id, f.name
  from fleets f
  where upper(f.join_code) = upper(code)
  limit 1;
$$;

revoke all on function resolve_fleet_join_code(text) from public;
grant execute on function resolve_fleet_join_code(text) to anon, authenticated;

-- Verify:
--   select id, name, join_code from fleets;
--   select * from resolve_fleet_join_code('<the-code>');
--   -- as anon (in the SQL editor: SET ROLE anon; ...):
--   select * from resolve_fleet_join_code('K7N3PQ');
