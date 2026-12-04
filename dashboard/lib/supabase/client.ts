// Browser-side Supabase client. Used by client components ("use client").
// Reads cookies directly via document.cookie; no cookie-handling override
// needed. Safe to import from any client component.

import { createBrowserClient } from "@supabase/ssr";

export function createSupabaseBrowserClient() {
  return createBrowserClient(
    process.env.NEXT_PUBLIC_SUPABASE_URL!,
    process.env.NEXT_PUBLIC_SUPABASE_ANON_KEY!,
  );
}
