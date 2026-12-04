// Magic-link landing endpoint.
//
// When the user clicks the link in their email, Supabase Auth sends
// them here with `?code=...` (PKCE flow) or `?token_hash=...&type=...`
// (OTP flow). We exchange that for a session cookie via the SSR
// client, then bounce to the protected app (or wherever they were
// trying to go pre-login).
//
// On any failure → /login with `?error=...` so the user sees the
// reason instead of a blank screen.

import { NextResponse, type NextRequest } from "next/server";
import { createSupabaseServerClient } from "@/lib/supabase/server";

export async function GET(request: NextRequest) {
  const url = new URL(request.url);
  const code = url.searchParams.get("code");
  const next = url.searchParams.get("next") ?? "/";

  if (!code) {
    const loginUrl = new URL("/login", request.url);
    loginUrl.searchParams.set("error", "missing_code");
    return NextResponse.redirect(loginUrl);
  }

  const supabase = await createSupabaseServerClient();
  const { error } = await supabase.auth.exchangeCodeForSession(code);

  if (error) {
    const loginUrl = new URL("/login", request.url);
    loginUrl.searchParams.set("error", error.message);
    return NextResponse.redirect(loginUrl);
  }

  // Successful exchange — session cookie is now set. Send the user
  // to the protected app (or to wherever they were trying to go
  // before being bounced to /login).
  return NextResponse.redirect(new URL(next, request.url));
}
