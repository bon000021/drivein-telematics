"use client";

// Driver-invite panel (migration 018) — sits above the driver table
// on the Drivers page. Shows the require-invite enforcement state
// with a toggle, the open (unclaimed) invites with revoke buttons,
// and the entry point to the invite-creation dialog.

import { useState, useTransition } from "react";
import { useRouter } from "next/navigation";
import { Loader2, Plus, ShieldCheck, ShieldOff, X } from "lucide-react";

import { Button } from "@/components/ui/button";
import { InviteDriverDialog } from "./invite-driver-dialog";
import { revokeInvite, setRequireInvite } from "@/lib/actions/invites";
import type { DriverInvite } from "@/lib/queries/invites";

export function InvitePanel({
  fleetId,
  invites,
  requireInvite,
}: {
  fleetId: string;
  invites: DriverInvite[];
  requireInvite: boolean;
}) {
  const [dialogOpen, setDialogOpen] = useState(false);
  const [busyId, setBusyId] = useState<string | null>(null);
  const [toggling, setToggling] = useState(false);
  const [, startTransition] = useTransition();
  const router = useRouter();

  function handleRevoke(invite: DriverInvite) {
    if (busyId) return;
    if (
      !window.confirm(
        `Revoke the invite for ${invite.name}? Their code stops working immediately.`,
      )
    ) {
      return;
    }
    setBusyId(invite.id);
    startTransition(async () => {
      const result = await revokeInvite({ id: invite.id });
      setBusyId(null);
      if (!result.ok) {
        window.alert(`Failed: ${result.error}`);
        return;
      }
      router.refresh();
    });
  }

  function handleToggle() {
    if (toggling) return;
    const next = !requireInvite;
    if (
      !window.confirm(
        next
          ? "Require invite codes? New drivers will need a personal code from you (existing drivers are unaffected, reinstalls still work)."
          : "Stop requiring invite codes? Anyone with the fleet code can self-register as a pending driver again.",
      )
    ) {
      return;
    }
    setToggling(true);
    startTransition(async () => {
      const result = await setRequireInvite({ fleetId, value: next });
      setToggling(false);
      if (!result.ok) {
        window.alert(`Failed: ${result.error}`);
        return;
      }
      router.refresh();
    });
  }

  return (
    <div className="rounded-md border border-border bg-card p-4 space-y-3">
      <div className="flex items-center justify-between gap-4">
        <div className="flex items-start gap-2.5">
          {requireInvite ? (
            <ShieldCheck className="h-4.5 w-4.5 mt-0.5 text-green-600 shrink-0" />
          ) : (
            <ShieldOff className="h-4.5 w-4.5 mt-0.5 text-muted-foreground shrink-0" />
          )}
          <div>
            <p className="text-sm font-medium">
              Invite codes{" "}
              {requireInvite ? "required" : "not required"}
            </p>
            <p className="text-xs text-muted-foreground">
              {requireInvite
                ? "New drivers must enter a personal single-use code you create here — nobody can join under a name you didn't vet."
                : "Anyone with the fleet code can self-register (they appear as Pending until you approve them)."}
            </p>
          </div>
        </div>
        <div className="flex items-center gap-2 shrink-0">
          <Button
            variant="outline"
            size="sm"
            onClick={handleToggle}
            disabled={toggling}
          >
            {toggling ? (
              <Loader2 className="h-3.5 w-3.5 animate-spin" />
            ) : requireInvite ? (
              "Turn off"
            ) : (
              "Require invites"
            )}
          </Button>
          <Button size="sm" onClick={() => setDialogOpen(true)}>
            <Plus className="h-4 w-4 mr-1" />
            Invite driver
          </Button>
        </div>
      </div>

      {invites.length > 0 && (
        <ul className="divide-y divide-border border-t border-border pt-1">
          {invites.map((inv) => {
            const expired = new Date(inv.expires_at).getTime() < Date.now();
            return (
              <li
                key={inv.id}
                className="flex items-center justify-between gap-3 py-2"
              >
                <div className="min-w-0">
                  <p className="text-sm font-medium truncate">
                    {inv.name}
                    {expired && (
                      <span className="ml-2 inline-flex items-center rounded-full border border-red-500/30 bg-red-500/10 px-2 py-0.5 text-[10px] font-medium text-red-600">
                        Expired
                      </span>
                    )}
                  </p>
                  <p className="text-xs text-muted-foreground tabular-nums">
                    {inv.phone ?? "—"} · expires{" "}
                    {new Date(inv.expires_at).toLocaleDateString(undefined, {
                      day: "2-digit",
                      month: "short",
                    })}
                  </p>
                </div>
                <Button
                  variant="ghost"
                  size="icon"
                  title="Revoke invite"
                  disabled={busyId !== null}
                  onClick={() => handleRevoke(inv)}
                >
                  {busyId === inv.id ? (
                    <Loader2 className="h-4 w-4 animate-spin" />
                  ) : (
                    <X className="h-4 w-4 text-destructive" />
                  )}
                </Button>
              </li>
            );
          })}
        </ul>
      )}

      {dialogOpen && (
        <InviteDriverDialog
          open
          onOpenChange={(o) => setDialogOpen(o)}
          fleetId={fleetId}
        />
      )}
    </div>
  );
}
