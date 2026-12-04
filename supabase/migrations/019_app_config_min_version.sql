-- Migration 019 — app_config table + mandatory-update floor.
--
-- `min_supported_build` drives the in-app forced-update gate
-- (lib/screens/update_required_screen.dart): on start/resume the app
-- compares its own versionCode against this value and, when below,
-- shows a non-dismissible "Update required" overlay that only offers
-- the Play Store. Raising this number remotely force-upgrades the
-- entire installed base — no app release needed to flip it.
--
-- Set it CAUTIOUSLY: a build that's below the floor is bricked into
-- the update screen (that's the point). The app fails OPEN when the
-- fetch fails, so a bad network never locks drivers out.
--
-- Idempotent.

create table if not exists app_config (
  key text primary key,
  value text not null,
  updated_at timestamptz not null default now()
);

alter table app_config enable row level security;

-- Read-only for everyone; writes only via SQL editor / service role.
drop policy if exists "anyone can read app config" on app_config;
create policy "anyone can read app config"
  on app_config for select
  to anon, authenticated
  using (true);

-- Build 2 (1.0.1) is the first version with working self-registration
-- AND the update gate itself. Build 1 predates the gate so it can't
-- be forced — but it's also the broken-upload build, superseded the
-- same week it shipped.
insert into app_config (key, value) values ('min_supported_build', '2')
  on conflict (key) do nothing;

-- Verify:
--   select * from app_config;
--   -- as anon: set role anon; select value from app_config
--   --   where key = 'min_supported_build'; reset role;
-- To force-upgrade later:
--   update app_config set value = '3', updated_at = now()
--     where key = 'min_supported_build';
