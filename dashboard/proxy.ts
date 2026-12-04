// Next.js 16 proxy entrypoint (formerly middleware.ts). Runs on
// every matching request to keep the Supabase auth cookie fresh +
// enforce the logged-in gate.
//
// The matcher excludes static assets + Next.js internals so the
// proxy doesn't add latency to image/font/JS bundle requests. Auth
// callback IS included because that's where the OTP exchange writes
// cookies.

import type { NextRequest } from "next/server";
import { updateSupabaseSession } from "@/lib/supabase/proxy";

export async function proxy(request: NextRequest) {
  return await updateSupabaseSession(request);
}

export const config = {
  matcher: [
    /*
     * Match all paths except:
     *   _next/static, _next/image — Next.js internals
     *   favicon.ico, *.svg, *.png, *.jpg, etc. — static assets
     *
     * Auth routes (/login, /auth/callback, /lockout) ARE matched —
     * the proxy lets them through but still refreshes the cookie if
     * a session exists.
     */
    "/((?!_next/static|_next/image|favicon.ico|.*\\.(?:svg|png|jpg|jpeg|gif|webp)$).*)",
  ],
};
