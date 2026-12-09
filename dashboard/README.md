# DriveIn Fleet Console

Next.js 16 + TypeScript + Tailwind v4 + shadcn/ui + Supabase. Web
dashboard for fleet managers to see their drivers' scores and trips
— pairs with the Flutter phone app that records the data.

## Local development

1. **Prerequisites:** Node 20+ (24 also fine). `node --version` to check.

2. **Install dependencies** (first checkout only):
   ```
   cd dashboard
   npm install
   ```

3. **Set up env vars.** Copy the template and fill in your Supabase
   project's URL + anon key — same values the phone app uses (see
   `lib/core/secrets.dart` in the parent repo).
   ```
   cp .env.local.example .env.local
   # edit .env.local
   ```

4. **Run the dev server:**
   ```
   npm run dev
   ```
   Open http://localhost:3000. The proxy will bounce you to
   `/login` since you have no session yet.

5. **Sign in.** You need to have been invited via Supabase
   Authentication → Users → Invite (signups are disabled
   globally). After clicking the magic-link email, you'll land on
   `/lockout` unless you're in `fleet_users` for a fleet OR in
   `drivein_admins`.

## Authentication flow

```
   Browser
   ─ visits /
     └─ proxy.ts runs Supabase session refresh + auth gate
         ├─ no session → redirect to /login
         └─ session → continue
   ─ /login submits email
     └─ supabase.auth.signInWithOtp() — magic link emailed
   ─ click magic link in inbox
     └─ /auth/callback?code=...
         ├─ exchangeCodeForSession — session cookie set
         └─ redirect to / (or `next` query param)
   ─ / renders
     └─ loadViewer() — auth user + fleet memberships + admin status
         ├─ no fleets AND not admin → /lockout
         └─ otherwise → AppShell + page content
```

See [`lib/auth/viewer.ts`](lib/auth/viewer.ts) for the viewer model
that every protected page reads.

## File layout

```
dashboard/
├── app/
│   ├── (app)/                  # protected route group
│   │   ├── layout.tsx          # auth gate + AppShell wrap
│   │   ├── page.tsx            # / — fleet overview
│   │   ├── drivers/            # driver list, driver detail, per-trip detail
│   │   ├── requests/           # driver trip-deletion requests
│   │   └── admin/              # cross-fleet overview, activity log, analytics
│   ├── api/                    # active-trips poll + CSV trip export
│   ├── auth/                   # magic-link callback + signout
│   ├── login/, lockout/        # sign-in, and authed-but-no-fleet
│   ├── privacy/, contact/, delete-data/   # public policy pages
│   ├── globals.css             # Tailwind v4 + shadcn tokens
│   └── layout.tsx              # html/body shell, Inter font
├── components/
│   ├── overview/               # KPI tiles, driver table, recent trips, export
│   ├── driver-detail/          # score chart, trip list, insights, exclusions
│   ├── trip-detail/            # route map, event list, score header, stats
│   ├── drivers/                # create / edit / invite / delete dialogs
│   ├── admin/                  # analytics charts
│   ├── app-shell.tsx           # header + sidebar
│   └── ui/                     # shadcn components
├── lib/
│   ├── auth/viewer.ts          # request-cached viewer loader
│   ├── queries/                # read paths (overview, driver, trip, admin, audit)
│   ├── actions/                # server actions (drivers, invites, exclusions)
│   ├── intelligence/           # trends + deletion triage, ported from the app
│   ├── audit.ts, csv.ts, polyline.ts, scoring.ts
│   └── supabase/               # browser, server and proxy clients
├── proxy.ts                    # Next.js 16 proxy (session refresh + gate)
├── components.json             # shadcn config
└── .env.local.example          # template — copy to .env.local (gitignored)
```

## What is implemented

- **Auth.** Magic-link sign-in, callback handler, sign-out, session
  refresh on every request, route-level redirects.
- **Access control.** Lockout for users without fleet membership;
  admin surfaces gated by the `drivein_admins` table.
- **Fleet overview.** KPI tiles, a driver table sorted riskiest-first,
  a recent-trips panel, a live active-trip banner, and CSV export.
- **Driver detail.** Score chart over time, trip list, coaching
  insights from `lib/intelligence/trends.ts`, and excluded trips.
- **Per-trip detail.** Route map drawn from the uploaded polyline,
  harsh-event list, score header and trip stats.
- **Driver management.** Create, edit, invite and soft-delete, with
  every state-changing action written to an append-only audit log.
- **Trip exclusion.** Managers soft-exclude a trip. Drivers request
  deletion from the phone and managers approve or reject, with an
  automatic triage recommendation from `lib/intelligence/`.
- **Admin.** Cross-fleet overview, per-fleet drill-down, activity log
  and analytics.

The score shown for a trip is computed on the phone and uploaded; the
dashboard never re-scores. See the root README for how scoring works.
