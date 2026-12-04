# Supabase setup — click-by-click

This is the procedure for spinning up (or rebuilding) the DriveIn
backend on Supabase from scratch. ~10 minutes end-to-end if you've
done it once before. The four SQL files referenced here live in this
same `supabase/` folder.

## When to run this

- **First-time setup** on a fresh Supabase project: do all 8 steps.
- **Re-applying schema changes after a `schema.sql` edit**: only step 4.
- **Re-applying policy changes after a `policies.sql` edit**: only step 5.
- **A new fleet onboarding**: only the relevant `insert into fleets / drivers / fleet_users` from `seed.sql` — copy the pattern.

## What you need before starting

- A Supabase account (use "Continue with GitHub").
- A real UUID for your test driver (the one your phone already
  generated — see step 6 below).
- Your editor open to `lib/core/secrets.dart` (the secrets file is
  gitignored — keys go here and only here).

---

## 1. Create the Supabase project

1. Go to https://supabase.com/dashboard → **New project**.
2. Name it (e.g. `drivein-fleet`).
3. Set a strong DB password and SAVE IT — Supabase will not show it
   again, and you'll need it for any future direct Postgres access.
4. Choose the region closest to your users (Mumbai / Singapore for
   India).
5. Click Create. Wait ~2 minutes for provisioning.

## 2. Confirm the right security defaults

Project Settings → Configuration → API. You should see:

- ✅ **Enable Data API**
- ✅ **Automatically expose new tables**
- ☐ **Enable automatic RLS** (we enable RLS explicitly per table in
  step 5; the auto-enable trigger sometimes races against our
  CREATE TABLE statements)

## 3. Grab your project credentials

Project Settings → API:

- Copy **Project URL** (looks like `https://xxxxxx.supabase.co`)
- Tab **Legacy anon, service_role API keys** → copy the **anon public**
  key (a long string starting with `eyJ...`)

Open `lib/core/secrets.dart` (gitignored) and paste:

```dart
const String kSupabaseUrl = 'https://<your-ref>.supabase.co';
const String kSupabaseAnonKey = 'eyJhbGc...';
```

You do NOT need the service-role key in the app. Keep that one out
of git, out of Slack, out of anywhere. It bypasses ALL RLS and would
be catastrophic if leaked.

## 4. Create the tables — `schema.sql`

SQL Editor → New query → paste the entire contents of
`supabase/schema.sql` → **Run** (or Ctrl-Enter).

Expected output: "Success. No rows returned."

Verify: Table Editor → you should see **fleets**, **drivers**,
**trips**, **fleet_users** in the left sidebar.

> ⚠️ This `drops` the verification `trips` table from Part 1 if it
> exists, then creates everything fresh. Re-running on production
> would wipe real data — only re-run during dev / when migrating.

## 5. Apply RLS policies — `policies.sql`

SQL Editor → New query → paste `supabase/policies.sql` → **Run**.

Expected output: "Success. No rows returned."

Verify: Table Editor → click any table → the lock icon next to the
table name should be green / on. Authentication → Policies should
list 5 policies across the 4 tables.

## 6. Seed your fleet + driver — `seed.sql`

This is the one file that needs editing before running.

1. On your phone: open the app → **Profile** → **Beta Testing** → look at
   the "Fleet Upload (dev)" tile. Copy the `driver_id` UUID shown
   there.
2. Open `supabase/seed.sql` → replace `<PASTE_YOUR_DRIVER_ID_HERE>`
   with that UUID. Don't commit this edit; the file is meant as a
   template.
3. Supabase SQL Editor → New query → paste the edited file → **Run**.

Verify: Table Editor → **fleets** has 1 row ("DriveIn Beta Fleet"),
**drivers** has 1 row (the demo driver seeded above).

## 7. Test the round trip

1. On the phone (no rebuild needed if the keys haven't changed):
   record a trip and stop.
2. Beta Testing → "Fleet Upload (dev)" → should show
   `last enqueue: queued (trip_id=…)` and the queue count should
   briefly tick up.
3. Tap **Flush now** (or wait — the worker auto-fires after enqueue).
4. SnackBar should show `Upload: 1 ok / 0 failed / 0 backoff`.
5. Supabase Table Editor → **trips** → your row should be there with
   `driver_id` and `fleet_id` matching what's in `drivers` / `fleets`.

If the upload fails with `HTTP 409 / conflict / foreign key violation`,
your phone's driver_id doesn't match what's in `drivers` — go back to
step 6 with the correct value, or `update drivers set id = '...'` to
the right UUID.

## 8. (Optional now, required for Part 3) Make yourself a fleet manager

To preview the dashboard later:

1. Authentication → Users → **Invite user** with your email.
2. Check your inbox → click the magic link to confirm.
3. Authentication → Users → click your row → copy the `User UID`.
4. Edit `supabase/seed.sql` → uncomment the `fleet_users` insert at
   the bottom → paste your User UID → run.

After this, when the dashboard ships (Part 3), you log in with the
same email magic link and you'll see this fleet's data.

---

## Operational notes

- **Adding columns to `trips` later:** Edit `schema.sql` for posterity
  and run an `alter table trips add column ...` in the SQL Editor.
  Don't re-run the whole schema.sql — that would wipe data.
- **Onboarding a new fleet:** Insert into `fleets` (gets a new UUID),
  then `drivers` rows for each phone in that fleet, then `fleet_users`
  rows for each manager. The fleet's drivers need to set their
  `fleet_id` pref on the Beta Testing tile to match the new fleet UUID.
- **Schema drift checks:** Periodically compare what's in the Supabase
  Studio (Database → Tables → "Generate types") against `schema.sql`.
  If they diverge, fold the changes back into the file and commit.
- **Backups:** Supabase free tier does daily backups automatically.
  For piloting that's enough; for paying customers we'd configure
  point-in-time recovery and a separate off-platform snapshot job.
