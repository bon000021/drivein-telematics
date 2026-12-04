// Protected route layout — wraps everything inside the (app) route
// group. Three responsibilities:
//
//   1. Refresh and validate the viewer (loadViewer).
//   2. Lockout users with no fleet membership.
//   3. Render the app shell (header + sidebar + main slot).
//
// Middleware has already ensured a session cookie exists for any
// non-auth path, but we re-check via loadViewer because middleware
// uses getClaims() (cheap JWT verify) while we want a real DB-
// backed user record + fleet memberships for the shell.

import { redirect } from "next/navigation";
import { loadViewer } from "@/lib/auth/viewer";
import { AppShell } from "@/components/app-shell";
import { createSupabaseServerClient } from "@/lib/supabase/server";
import { countPendingDeletionRequests } from "@/lib/queries/deletion-requests";

export default async function AppLayout({
  children,
}: {
  children: React.ReactNode;
}) {
  const viewer = await loadViewer();
  if (!viewer) {
    // Should never happen — middleware would have bounced — but
    // covers the race where the cookie was valid in middleware and
    // got invalidated by the time the layout ran.
    redirect("/login");
  }
  if (viewer.fleets.length === 0 && !viewer.isDriveInAdmin) {
    // Authenticated but unmapped. DriveIn admins bypass this gate
    // because they don't need a fleet_users row to do their job.
    redirect("/lockout");
  }
  // Pending-requests badge in the sidebar. Cheap count-only query
  // (head=true). Failure is non-fatal — the layout still renders
  // without a badge.
  let pendingRequests = 0;
  try {
    const supabase = await createSupabaseServerClient();
    pendingRequests = await countPendingDeletionRequests(supabase);
  } catch {
    pendingRequests = 0;
  }
  return (
    <AppShell viewer={viewer} pendingRequests={pendingRequests}>
      {children}
    </AppShell>
  );
}
