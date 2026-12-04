"use client";

// Destructive-confirm dialog for deleting a driver. Spells out the
// cascade impact (trips will be deleted too) so the manager can't
// nuke a driver's history without acknowledging it.

import { useState, useTransition } from "react";

import { Button } from "@/components/ui/button";
import {
  Dialog,
  DialogContent,
  DialogDescription,
  DialogFooter,
  DialogHeader,
  DialogTitle,
} from "@/components/ui/dialog";

import { deleteDriver } from "@/lib/actions/drivers";
import type { ManagedDriver } from "@/lib/queries/drivers";

export function DeleteDriverDialog({
  open,
  onOpenChange,
  driver,
}: {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  driver: ManagedDriver;
}) {
  const [error, setError] = useState<string | null>(null);
  const [pending, startTransition] = useTransition();

  function onConfirm() {
    setError(null);
    startTransition(async () => {
      const result = await deleteDriver({ id: driver.id });
      if (!result.ok) {
        setError(result.error);
        return;
      }
      onOpenChange(false);
    });
  }

  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent>
        <DialogHeader>
          <DialogTitle>Deactivate {driver.name}?</DialogTitle>
          <DialogDescription>
            They&apos;ll be hidden from the active drivers list and from
            the Overview. Their trip history is preserved (still
            visible if you open their detail page directly, and
            counted in any historical fleet analytics). Re-activation
            isn&apos;t available in the dashboard yet — contact DriveIn
            support if you need them back.
          </DialogDescription>
        </DialogHeader>

        {error && (
          <p className="text-sm text-destructive py-2" role="alert">
            {error}
          </p>
        )}

        <DialogFooter>
          <Button
            type="button"
            variant="outline"
            onClick={() => onOpenChange(false)}
            disabled={pending}
          >
            Cancel
          </Button>
          <Button
            type="button"
            variant="destructive"
            onClick={onConfirm}
            disabled={pending}
          >
            {pending ? "Deactivating…" : "Deactivate driver"}
          </Button>
        </DialogFooter>
      </DialogContent>
    </Dialog>
  );
}
