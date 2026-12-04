// Proxy-flavoured Supabase client. Runs on EVERY request (configured
// in dashboard/proxy.ts) so the session cookie gets refreshed before
// the page renders. Without this, expired tokens reach server
// components and require a refresh inside the render path — slower
// and racier (see "concurrent requests with same expired session" in
// @supabase/ssr README).
//
// Also enforces the auth boundary: any non-auth path without a
// session redirects to /login.
//
// (Next.js 16 renamed the `middleware` file convention to `proxy`.
// The behaviour is unchanged — same per-request hook, same response
// shape. We just import this helper from `proxy.ts` instead.)

import { createServerClient } from "@supabase/ssr";
import { NextResponse, type NextRequest } from "next/server";

export async function updateSupabaseSession(request: NextRequest) {
  let response = NextResponse.next({ request });

  const supabase = createServerClient(
    process.env.NEXT_PUBLIC_SUPABASE_URL!,
    process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!,
    {
      cookies: {
        getAll() {
          return request.cookies.getAll();
        },
        setAll(cookiesToSet) {
          cookiesToSet.forEach(({ name, value }) =>
            request.cookies.set(name, value),
          );
          response = NextResponse.next({ request });
          cookiesToSet.forEach(({ name, value, options }) =>
            response.cookies.set(name, value, options),
          );
        },
      },
    },
  );

  // getClaims() validates the JWT (locally via JWKS for asymmetric
  // keys, else against the auth server). Don't use getSession() for
  // auth decisions — it trusts the cookie blindly. See @supabase/ssr
  // README "getSession vs getUser vs getClaims".
  const { data: claims } = await supabase.auth.getClaims();
  const isLoggedIn = claims !== null && claims !== undefined;

  const path = request.nextUrl.pathname;
  const isAuthRoute =
    path === "/login" ||
    path.startsWith("/auth/") ||
    path === "/lockout" ||
    // Public legal/contact pages — linked from the Play Store listing,
    // must be reachable by Google's reviewers and users without accounts.
    path === "/privacy" ||
    path === "/contact" ||
    path === "/delete-data";

  // Logged-out users hitting anything except auth routes → /login.
  if (!isLoggedIn && !isAuthRoute) {
    const loginUrl = request.nextUrl.clone();
    loginUrl.pathname = "/login";
    loginUrl.searchParams.set("next", path);
    return NextResponse.redirect(loginUrl);
  }

  // Logged-in users hitting the login page → bounce them to /.
  if (isLoggedIn && path === "/login") {
    const homeUrl = request.nextUrl.clone();
    homeUrl.pathname = "/";
    homeUrl.search = "";
    return NextResponse.redirect(homeUrl);
  }

  return response;
}
