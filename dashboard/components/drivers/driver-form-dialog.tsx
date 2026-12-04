"use client";

// Add-or-edit dialog. Same form for both modes — caller passes
// `mode: 'create' | 'edit'` and (for edit) the existing driver row
// to seed the form. Submits to the corresponding server action,
// shows server-side validation errors inline, closes + reloads on
// success.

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
import { Input } from "@/components/ui/input";
import { Label } from "@/components/ui/label";

import { createDriver, updateDriver } from "@/lib/actions/drivers";
import type { ManagedDriver } from "@/lib/queries/drivers";

// Vehicle-class selector removed for the pilot (2026-07-05): every
// pilot driver is a car, and exposing the choice invited
// misconfiguration (a wrong class silently changes scoring
// thresholds). New drivers are created as 'car'; edits preserve
// whatever class the row already has, so any manually-set class in
// the DB survives round-trips through this dialog. The per-class
// ScoringConfig profiles and the DB column are untouched — re-adding
// the selector is a UI-only change when multi-vehicle fleets arrive.

type Mode = "create" | "edit";

export function DriverFormDialog({
  open,
  onOpenChange,
  mode,
  fleetId,
  driver,
}: {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  mode: Mode;
  fleetId: string;
  driver?: ManagedDriver;
}) {
  // Seed form fields from driver when editing; empty for create.
  // Reset on every open so closing + reopening clears stale state.
  const seedName = mode === "edit" ? driver?.name ?? "" : "";
  const seedPhone = mode === "edit" ? driver?.phone ?? "" : "";
  const seedEmail = mode === "edit" ? driver?.email ?? "" : "";
  // Fixed for the pilot — see the note above. Edit preserves the
  // row's existing class; create defaults to 'car'.
  const vehicleClass =
    mode === "edit" ? driver?.vehicle_class ?? "car" : "car";

  const [name, setName] = useState(seedName);
  const [phone, setPhone] = useState(seedPhone);
  const [email, setEmail] = useState(seedEmail);
  const [error, setError] = useState<string | null>(null);
  const [pending, startTransition] = useTransition();

  // Reset form to seed values whenever the dialog opens.
  function handleOpenChange(next: boolean) {
    if (next) {
      setName(seedName);
      setPhone(seedPhone);
      setEmail(seedEmail);
      setError(null);
    }
    onOpenChange(next);
  }

  function onSubmit(e: React.FormEvent<HTMLFormElement>) {
    e.preventDefault();
    setError(null);
    startTransition(async () => {
      const result =
        mode === "create"
          ? await createDriver({
              fleetId,
              name,
              phone,
              email: email || undefined,
              vehicleClass,
            })
          : await updateDriver({
              id: driver!.id,
              name,
              phone,
              email: email || undefined,
              vehicleClass,
            });

      if (!result.ok) {
        setError(result.error);
        return;
      }
      // Server action revalidated the route; Next will refresh
      // the parent server component's data on next paint.
      onOpenChange(false);
    });
  }

  return (
    <Dialog open={open} onOpenChange={handleOpenChange}>
      <DialogContent>
        <form onSubmit={onSubmit}>
          <DialogHeader>
            <DialogTitle>
              {mode === "create" ? "Add driver" : "Edit driver"}
            </DialogTitle>
            <DialogDescription>
              {mode === "create"
                ? "New driver joins this fleet immediately."
                : "Changes apply immediately to the driver's record."}
            </DialogDescription>
          </DialogHeader>

          <div className="space-y-4 py-4">
            <div className="space-y-1.5">
              <Label htmlFor="driver-name">Name</Label>
              <Input
                id="driver-name"
                value={name}
                onChange={(e) => setName(e.target.value)}
                placeholder="Full name"
                required
                disabled={pending}
                autoFocus
              />
            </div>

            <div className="space-y-1.5">
              <Label htmlFor="driver-phone">Phone</Label>
              <Input
                id="driver-phone"
                value={phone}
                onChange={(e) => setPhone(e.target.value)}
                placeholder="+91 98765 43210"
                required
                disabled={pending}
                inputMode="tel"
              />
            </div>

            <div className="space-y-1.5">
              <Label htmlFor="driver-email">Email (optional)</Label>
              <Input
                id="driver-email"
                type="email"
                value={email}
                onChange={(e) => setEmail(e.target.value)}
                placeholder="driver@example.com"
                disabled={pending}
                inputMode="email"
                autoComplete="off"
              />
            </div>

            {error && (
              <p className="text-sm text-destructive" role="alert">
                {error}
              </p>
            )}
          </div>

          <DialogFooter>
            <Button
              type="button"
              variant="outline"
              onClick={() => onOpenChange(false)}
              disabled={pending}
            >
              Cancel
            </Button>
            <Button type="submit" disabled={pending}>
              {pending
                ? "Saving…"
                : mode === "create"
                  ? "Add driver"
                  : "Save changes"}
            </Button>
          </DialogFooter>
        </form>
      </DialogContent>
    </Dialog>
  );
}
