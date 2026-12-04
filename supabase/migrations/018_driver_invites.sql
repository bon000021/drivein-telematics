-- Migration 018 — driver invite codes (identity verification).
--
-- Closes the impersonation gap in self-registration (migration 016):
-- the fleet code is shared by every driver, so anyone holding it can
-- register any name/phone and the manager can't tell who actually
-- sent it. Invites flip the direction of trust: the MANAGER creates
-- the driver (name + phone they already know from employment records)
-- and hands a single-use 8-character code to that specific person.
-- The phone joins with fleet code + invite code; the claim binds the
-- device-derived driver id to the manager's pre-vetted record, so the
-- row arrives APPROVED — the invite is the vetting.
--
-- Per-fleet enforcement: `fleets.require_invite` (default FALSE).
--   - FALSE → join flow is unchanged (self-register pending). The
--     Play-review fleet stays in this mode so Google's reviewers get
--     in with just the fleet code from the App-access notes.
--   - TRUE → the app demands an invite code after the fleet code.
--     (Old app versions can still self-register PENDING rows — the
--     manager simply doesn't approve strangers; DB posture of 016 is
--     unchanged. Enforcement is "approved requires invite", not
--     "pending impossible".)
--
-- Code format: 8-char Crockford Base32 (vs the fleet code's 6) —
-- the different length visually distinguishes the two codes, and
-- 32^8 ≈ 1.1e12 makes per-fleet brute force infeasible at Supabase
-- rate limits, especially with single-use codes and 7-day expiry.
-- Only the SHA-256 hash is stored; the plaintext is shown to the
-- manager exactly once at creation.
--
-- Reinstall path: a device whose drivers row already exists in the
-- fleet passes `claim_driver_invite` with NO code ('already_registered')
-- — a reinstalling driver never needs to bother the manager.
--
-- Idempotent.

-- ── 1. Per-fleet enforcement flag ───────────────────────────────────
alter table fleets
  add column if not exists require_invite boolean not null default false;

-- ── 2. Invites table ────────────────────────────────────────────────
create table if not exists driver_invites (
  id uuid primary key default gen_random_uuid(),
  fleet_id uuid not null references fleets(id) on delete cascade,
  name text not null,
  phone text,
  vehicle_class text not null default 'car',
  code_hash text not null,
  created_by uuid not null,           -- auth.uid() of the manager
  created_at timestamptz not null default now(),
  expires_at timestamptz not null,
  claimed_at timestamptz,
  claimed_driver_id uuid              -- drivers.id once claimed
);

create index if not exists driver_invites_fleet_idx
  on driver_invites (fleet_id);
-- Claim lookup path; partial index keeps it small and makes open
-- codes unique per fleet.
create unique index if not exists driver_invites_open_code_uidx
  on driver_invites (fleet_id, code_hash)
  where claimed_at is null;

alter table driver_invites enable row level security;

-- Fleet members see and revoke (delete) their own fleet's invites.
-- No INSERT policy: creation goes through the SECURITY DEFINER RPC
-- below, which is the only place the plaintext code ever exists.
-- No anon policies: the phone's claim also goes through an RPC.
drop policy if exists "fleet members read own invites" on driver_invites;
create policy "fleet members read own invites"
  on driver_invites for select
  to authenticated
  using (fleet_id in
    (select fleet_id from fleet_users where user_id = auth.uid()));

drop policy if exists "fleet members revoke own invites" on driver_invites;
create policy "fleet members revoke own invites"
  on driver_invites for delete
  to authenticated
  using (fleet_id in
    (select fleet_id from fleet_users where user_id = auth.uid()));

-- ── 3. Code generator (8-char, Crockford Base32) ────────────────────
create or replace function _gen_driver_invite_code()
returns text
language plpgsql
volatile
as $$
declare
  alphabet text := '23456789ABCDEFGHJKMNPQRSTVWXYZ';
  result text := '';
  i int;
begin
  for i in 1..8 loop
    result := result || substr(alphabet,
      1 + floor(random() * length(alphabet))::int, 1);
  end loop;
  return result;
end;
$$;

-- Shared hashing: uppercase → UTF8 → sha256 → hex. sha256() is a
-- Postgres builtin (11+) — no pgcrypto dependency.
create or replace function _hash_invite_code(code text)
returns text
language sql
immutable
as $$
  select encode(sha256(convert_to(upper(trim(code)), 'UTF8')), 'hex');
$$;

-- ── 4. Manager RPC: create an invite, return the code ONCE ──────────
create or replace function create_driver_invite(
  p_fleet_id uuid,
  p_name text,
  p_phone text,
  p_vehicle_class text default 'car'
)
returns table(invite_id uuid, code text, expires_at timestamptz)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_code text;
  v_row driver_invites%rowtype;
begin
  -- Membership gate — the definer bypasses RLS, so check explicitly.
  if not exists (
    select 1 from fleet_users
    where user_id = auth.uid() and fleet_id = p_fleet_id
  ) then
    raise exception 'not a member of this fleet';
  end if;

  if coalesce(trim(p_name), '') = '' then
    raise exception 'name is required';
  end if;
  if p_vehicle_class not in ('car', 'auto_rickshaw', 'school_van', 'bus') then
    raise exception 'invalid vehicle class';
  end if;

  v_code := _gen_driver_invite_code();
  insert into driver_invites
      (fleet_id, name, phone, vehicle_class, code_hash, created_by,
       expires_at)
    values
      (p_fleet_id, trim(p_name), nullif(trim(coalesce(p_phone, '')), ''),
       p_vehicle_class, _hash_invite_code(v_code), auth.uid(),
       now() + interval '7 days')
    returning * into v_row;

  return query select v_row.id, v_code, v_row.expires_at;
end;
$$;

revoke all on function create_driver_invite(uuid, text, text, text) from public;
grant execute on function create_driver_invite(uuid, text, text, text)
  to authenticated;

-- ── 5. Manager RPC: toggle per-fleet enforcement ────────────────────
-- RLS can't do column-scoped UPDATE grants, so the flag flips through
-- a definer function with its own membership check.
create or replace function set_fleet_require_invite(
  p_fleet_id uuid,
  p_value boolean
)
returns void
language plpgsql
security definer
set search_path = public
as $$
begin
  if not exists (
    select 1 from fleet_users
    where user_id = auth.uid() and fleet_id = p_fleet_id
  ) then
    raise exception 'not a member of this fleet';
  end if;
  update fleets set require_invite = p_value where id = p_fleet_id;
end;
$$;

revoke all on function set_fleet_require_invite(uuid, boolean) from public;
grant execute on function set_fleet_require_invite(uuid, boolean)
  to authenticated;

-- ── 6. Phone RPC: claim an invite (anon) ────────────────────────────
-- Single entry point for the join flow when require_invite is on.
-- Returns exactly one row; `status` is one of:
--   'already_registered' — this device already has an active drivers
--       row in this fleet (reinstall / rejoin). Code ignored.
--   'invite_required'    — no/empty code given and the device isn't
--       registered. UI should show the invite input.
--   'invalid'            — code doesn't match an open, unexpired
--       invite for this fleet.
--   'claimed'            — success; drivers row created (or rebound)
--       APPROVED with the manager-entered name/phone.
create or replace function claim_driver_invite(
  p_fleet_id uuid,
  p_device_id uuid,
  p_code text
)
returns table(status text, driver_name text)
language plpgsql
security definer
set search_path = public
as $$
declare
  v_existing drivers%rowtype;
  v_invite driver_invites%rowtype;
begin
  -- Reinstall fast path: active row for this device in this fleet.
  select * into v_existing
    from drivers
    where id = p_device_id and fleet_id = p_fleet_id
      and deleted_at is null;
  if found then
    return query select 'already_registered'::text, v_existing.name;
    return;
  end if;

  if coalesce(trim(p_code), '') = '' then
    return query select 'invite_required'::text, null::text;
    return;
  end if;

  select * into v_invite
    from driver_invites
    where fleet_id = p_fleet_id
      and code_hash = _hash_invite_code(p_code)
      and claimed_at is null
      and expires_at > now()
    for update;
  if not found then
    return query select 'invalid'::text, null::text;
    return;
  end if;

  -- Create or rebind the drivers row. A row with this device id may
  -- exist in ANOTHER fleet (driver switched employers) or soft-deleted
  -- in this one (deactivated, re-invited) — a fresh manager invite is
  -- the sanctioned way back in, so the upsert reactivates + moves it.
  insert into drivers (id, fleet_id, name, phone, vehicle_class,
                       approval_status)
    values (p_device_id, v_invite.fleet_id, v_invite.name,
            v_invite.phone, v_invite.vehicle_class, 'approved')
    on conflict (id) do update
      set fleet_id = excluded.fleet_id,
          name = excluded.name,
          phone = excluded.phone,
          vehicle_class = excluded.vehicle_class,
          approval_status = 'approved',
          deleted_at = null;

  update driver_invites
    set claimed_at = now(), claimed_driver_id = p_device_id
    where id = v_invite.id;

  return query select 'claimed'::text, v_invite.name;
end;
$$;

revoke all on function claim_driver_invite(uuid, uuid, text) from public;
grant execute on function claim_driver_invite(uuid, uuid, text)
  to anon, authenticated;

-- ── 7. resolve_fleet_join_code now surfaces require_invite ──────────
-- Return-type change requires drop + recreate (see migration 013 for
-- the original). Old app builds that don't read the new column are
-- unaffected — PostgREST returns it, they ignore it.
drop function if exists resolve_fleet_join_code(text);
create function resolve_fleet_join_code(code text)
returns table(id uuid, name text, require_invite boolean)
language sql
security definer
stable
set search_path = public
as $$
  select f.id, f.name, f.require_invite
  from fleets f
  where upper(f.join_code) = upper(code)
  limit 1;
$$;

revoke all on function resolve_fleet_join_code(text) from public;
grant execute on function resolve_fleet_join_code(text) to anon, authenticated;

-- Verify:
--   select create_driver_invite('<fleet>', 'Ramesh Kumar', '+91 98765 43210', 'car');
--   -- note the returned code, then as anon:
--   set role anon;
--   select * from claim_driver_invite('<fleet>', gen_random_uuid(), '<code>');
--   -- expect: ('claimed', 'Ramesh Kumar'); second call with same device id:
--   -- expect: ('already_registered', 'Ramesh Kumar')
--   select * from claim_driver_invite('<fleet>', gen_random_uuid(), 'WRONGCOD');
--   -- expect: ('invalid', null)
--   reset role;
--   select set_fleet_require_invite('<fleet>', true);
--   select * from resolve_fleet_join_code('<join-code>');
--   -- expect require_invite = true
