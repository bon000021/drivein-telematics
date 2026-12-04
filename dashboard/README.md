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
   Authentication → Users → Invite (Decision 2c: signups disabled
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
│   ├── (app)/                # protected route group
│   │   ├── layout.tsx        # auth gate + AppShell wrap
│   │   ├── page.tsx          # / — Overview (placeholder, M2)
│   │   ├── drivers/page.tsx  # /drivers (placeholder, M5)
│   │   └── admin/page.tsx    # /admin (placeholder, M6)
│   ├── auth/
│   │   ├── callback/route.ts # magic-link code → session cookie
│   │   └── signout/route.ts  # clear session + redirect
│   ├── login/page.tsx        # magic-link form
│   ├── lockout/page.tsx      # authed but no fleet membership
│   ├── globals.css           # Tailwind v4 + shadcn tokens
│   └── layout.tsx            # html/body shell, Inter font
├── components/
│   ├── app-shell.tsx         # header + sidebar
│   └── ui/                   # shadcn components
├── lib/
│   ├── auth/viewer.ts        # request-cached viewer loader
│   ├── supabase/
│   │   ├── client.ts         # browser client
│   │   ├── server.ts         # server-component client
│   │   └── proxy.ts          # proxy.ts request helper
│   └── utils.ts              # cn() class-name helper
├── proxy.ts                  # Next.js 16 proxy (session refresh + gate)
├── components.json           # shadcn config
└── .env.local                # gitignored — Supabase URL + anon key
```

## What ships in Milestone 1

- Auth: magic-link sign-in, callback handler, sign-out, session
  refresh on every request, route-level redirects.
- Access control: lockout for users without fleet membership;
  admin sidebar item gated by `drivein_admins` table.
- App shell: header (DriveIn wordmark, fleet name, email, logout)
  + sidebar (Overview, Drivers, Admin) + main slot.
- Placeholder pages for the three nav items.

Functional dashboard content lands in M2 onwards. See
[`../prompts/fleet_pipeline.md`](../prompts/fleet_pipeline.md) for
the full plan.

## Server-side setup that has to happen before login works

1. **Run `supabase/migrations/003_drivein_admins.sql`** (parent
   repo) on your Supabase project.
2. **Disable public sign-ups** in Supabase: Authentication →
   Providers → Email → uncheck "Allow new users to sign up". (May
   already be done.)
3. **Invite yourself** via Authentication → Users → Invite. Open
   the magic link in your email.
4. **Grab your User UID** from Authentication → Users → click your
   row.
5. **Map yourself as an admin and fleet member.** In SQL Editor:
   ```sql
   insert into drivein_admins (user_id)
   values ('<your-user-uid>')
   on conflict (user_id) do nothing;

   -- Also map yourself to the existing beta fleet so you see fleet
   -- views (not just admin views).
   insert into fleet_users (user_id, fleet_id, role)
   values ('<your-user-uid>',
           '00000000-0000-0000-0000-000000000001',
           'manager')
   on conflict (user_id, fleet_id) do nothing;
   ```

Then `npm run dev`, sign in, and you're in.

## Deploy

See [DEPLOY.md](DEPLOY.md).
