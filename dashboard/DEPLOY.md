# Deploying the dashboard to Vercel

The dashboard is a standard Next.js 16 app. Vercel handles
deployment natively — git push to `main`, deploy goes live.
~10 minutes for the one-time setup.

## One-time setup

1. **Sign in to Vercel** at https://vercel.com — use "Continue
   with GitHub" so you don't have to wire repo permissions
   manually.

2. **Import the repository.** Dashboard → **Add New** → **Project**
   → pick `bon000021/drivein`. Vercel scans the repo and notices
   the `dashboard/` folder isn't at the root.

3. **Configure the project:**
   - **Framework Preset:** Next.js (Vercel detects it).
   - **Root Directory:** click "Edit" → set to `dashboard`. This
     is the critical step — without it Vercel will try to build
     the Flutter app and fail.
   - **Build Command:** leave default (`next build`).
   - **Output Directory:** leave default (`.next`).
   - **Node.js Version:** 20.x or higher.

4. **Set environment variables.** Project Settings → Environment
   Variables → Add for **Production**, **Preview**, AND
   **Development**:
   - `NEXT_PUBLIC_SUPABASE_URL` = your Supabase project URL
   - `NEXT_PUBLIC_SUPABASE_ANON_KEY` = your Supabase anon key

   Same values as your local `dashboard/.env.local`. These are
   safe to expose in the browser bundle by Supabase's design (RLS
   handles security, not key secrecy).

5. **Deploy.** Vercel does an initial build automatically. ~2 min.
   You get a URL like `drivein-fleet.vercel.app` (or whatever name
   you picked). Open it — should redirect to `/login`.

6. **Update the Supabase Auth redirect URL.** Magic-link emails
   need to know where to send users post-click. In Supabase:
   Authentication → URL Configuration → **Site URL** = your Vercel
   URL (`https://drivein-fleet.vercel.app`). Under **Redirect
   URLs**, add:
   - `https://drivein-fleet.vercel.app/auth/callback`
   - `http://localhost:3000/auth/callback` (for local dev)

   Without this, magic-link emails redirect to localhost no matter
   where the user clicked from.

## Ongoing deploys

Vercel watches the `main` branch automatically:
- Push to `main` → production deploy (live URL updates).
- Push to any other branch / open a PR → preview deploy (per-PR
  URL like `drivein-fleet-git-feature-x.vercel.app`).

Preview deploys share env vars with production by default. If you
ever want previews to point at a separate staging Supabase project,
override the env vars in Vercel for the "Preview" environment.

## Custom domain (defer until you've signed first customer)

Project Settings → Domains → Add. Cloudflare or any registrar works.
Once a real domain is wired, update Supabase's Site URL + Redirect
URLs to match — magic links will start sending users there instead.

## Troubleshooting

**Build fails: "Module not found: Can't resolve '@/...'."**
Check the `Root Directory` setting is exactly `dashboard`. If it's
the repo root, Vercel runs `next build` from a folder without a
`tsconfig.json` and aliases break.

**Logged in but stuck on /lockout.**
You're authenticated but not in any `fleet_users` or `drivein_admins`.
Run the SQL inserts from `README.md` step 5 against your Supabase
project.

**Magic link goes to localhost instead of the deployed URL.**
The `Site URL` in Supabase Auth → URL Configuration is wrong (or
the user clicked an OLD email pre-config). Fix Site URL, send a
fresh link.

**Build succeeds, deploy URL shows blank page.**
Open browser dev tools. 99% of the time it's a missing env var.
Check Vercel's deployment logs → Function Logs.
