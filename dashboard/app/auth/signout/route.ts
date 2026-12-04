// Sign-out endpoint. POST clears the session cookie via Supabase
// and redirects to /login. GET supports the lockout page's link-
// based sign-out (single tap, no extra confirmation step).
//
// On any error we still redirect to /login — there's nothing useful
// to show on a failed sign-out, and the next request will see a stale
// session and trigger a fresh redirect anyway.

import { NextResponse, type NextRequest } from "next/server";
import { createSupabaseServerClient } from "@/lib/supabase/server";

async function signOutAndRedirect(request: NextRequest) {
  const supabase = await createSupabaseServerClient();
  await supabase.auth.signOut();
  return NextResponse.redirect(new URL("/login", request.url));
}

export async function POST(request: NextRequest) {
  return signOutAndRedirect(request);
}

export async function GET(request: NextRequest) {
  return signOutAndRedirect(request);
}
