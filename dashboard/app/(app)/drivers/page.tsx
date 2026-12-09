// Driver management page. Server-renders the driver list, hands
// off to the client list component for add/edit/delete dialogs +
// server-action mutations.

import { createSupabaseServerClient } from "@/lib/supabase/server";
import { loadViewer } from "@/lib/auth/viewer";
import { loadDriversForFleet } from "@/lib/queries/drivers";
import {
  loadOpenInvitesForFleet,
  loadRequireInvite,
} from "@/lib/queries/invites";
import { DriverList } from "@/components/drivers/driver-list";
import { InvitePanel } from "@/components/drivers/invite-panel";

export default async function DriversPage() {
  const viewer = await loadViewer();
  if (!viewer) return null; // layout guards, defensive

  if (viewer.fleets.length === 0) {
    // Admin-without-fleet: no driver list to render here. Cross-fleet
    // driver management lives under /admin instead.
    return (
      <div className="p-8 space-y-2 max-w-2xl">
        <h1 className="text-2xl font-semibold">Drivers</h1>
        <p className="text-muted-foreground text-sm">
          You&apos;re a DriveIn admin with no fleet membership. Use the
          admin views for cross-fleet driver management.
        </p>
      </div>
    );
  }

  const fleetId = viewer.fleets[0].id;
  const supabase = await createSupabaseServerClient();
  const [drivers, invites, requireInvite] = await Promise.all([
    loadDriversForFleet(supabase, fleetId),
    loadOpenInvitesForFleet(supabase, fleetId),
    loadRequireInvite(supabase, fleetId),
  ]);

  return (
    <div className="p-6 md:p-8 space-y-6 max-w-7xl mx-auto">
      <header className="space-y-1">
        <h1 className="text-2xl font-semibold tracking-tight">Drivers</h1>
        <p className="text-sm text-muted-foreground">
          Add, edit, or remove drivers from {viewer.fleets[0].name}.
        </p>
      </header>

      <InvitePanel
        fleetId={fleetId}
        invites={invites}
        requireInvite={requireInvite}
      />

      <DriverList fleetId={fleetId} drivers={drivers} />
    </div>
  );
}
