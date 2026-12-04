# `supabase/` — backend SQL & operational docs

This folder is the source-of-truth for DriveIn's Supabase backend.
Nothing here runs automatically — these files are for human
consumption and for hand-applying to a Supabase project via its SQL
Editor. The Supabase free tier doesn't include migration tooling and
we don't want it yet for an MVP.

## File map

| File | Purpose | When to run |
|---|---|---|
| [SETUP.md](SETUP.md) | Click-by-click guide for spinning up a fresh Supabase project end to end. Start here. | First-time setup, or onboarding a teammate. |
| [schema.sql](schema.sql) | The 4 tables (`fleets`, `drivers`, `trips`, `fleet_users`) + FKs + indexes. | First-time setup. Re-run only during dev when you've changed the schema and don't mind wiping data. |
| [policies.sql](policies.sql) | All Row-Level-Security policies. Drop-then-create so it's safe to re-run. | After every `policies.sql` edit. Cheap, no data impact. |
| [seed.sql](seed.sql) | Initial fleet + driver rows so your phone keeps uploading without reconfiguration. Has a `<PASTE_YOUR_DRIVER_ID_HERE>` placeholder. | First-time setup. Re-run = no-op (`on conflict do nothing`). |

## How schema changes happen

There's no migration runner. The workflow:

1. Edit `schema.sql` to document the intended state.
2. In Supabase SQL Editor, write the *delta* (e.g. `alter table trips
   add column foo text`) and run it. Don't re-run all of `schema.sql`
   — it would drop and recreate `trips`, wiping data.
3. Commit `schema.sql` so the file matches reality.

If schema and file drift, treat the SQL Editor / Studio as the source
of truth and update the file to match. We'll revisit a real migration
tool (Atlas, Sqitch, Supabase CLI migrations) once we have a paying
fleet — too much ceremony before then.

## Where things live

- **Connection details (URL + anon key)** → `lib/core/secrets.dart`
  (gitignored). Phone reads them at runtime.
- **Service-role key** → NOT in this repo, NOT in the phone, NOT in
  Slack. Only in Supabase Project Settings → API. Used for ad-hoc
  admin work via the Supabase web UI, where it's already loaded into
  your authenticated session.
- **Per-fleet data isolation** → enforced by RLS in `policies.sql`.
  Read [policies.sql](policies.sql) top-to-bottom — comments explain
  the threat model.
- **Authentication for the dashboard (Part 3)** → Supabase Auth email
  magic link, mapped to fleets via `fleet_users`. Drivers (the phone
  app) are NOT authenticated individually yet — they all share the
  anon key. See SETUP.md step 8 + the comment block at the top of
  policies.sql for the future migration to per-driver JWTs.

## Future work tracked here

- **Per-driver JWTs (option (c)).** When the first paying customer
  asks for "real" driver auth, replace the `with check (true)`
  policy in policies.sql with a JWT-claim check, and add a Supabase
  Edge Function that mints per-driver tokens from a fleet-join code.
- **Trip-events table.** The current schema only stores trip
  summaries. Per-event detail (lat/lng of each harsh-event) goes
  here when the dashboard needs to render harsh-event maps. Spec
  exists in [`../prompts/fleet_dashboard_architecture.md`](../prompts/fleet_dashboard_architecture.md).
- **On-demand raw CSV fetch.** For incidents that warrant deep
  inspection, we'd add a small endpoint that asks the phone for the
  per-trip CSV blob. Today the CSVs stay on-device.
- **Flow-data overlay for speed limits.** Per-fleet 85th-percentile
  observed speeds → relaxes OSM's strictness over time. Needs a
  `road_segment_observations` table.
