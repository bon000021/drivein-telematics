"use client";

// Driver-management table. Holds the local state for which dialog
// is open (none / add / edit / delete) and which driver row the
// edit/delete dialog is targeting. Server-side mutations happen
// inside the dialog components — this is the chrome.

import { useState, useTransition } from "react";
import Link from "next/link";
import { useRouter } from "next/navigation";
import {
  CheckCircle2,
  Loader2,
  MoreHorizontal,
  Pencil,
  Plus,
  Trash2,
} from "lucide-react";

import { Button } from "@/components/ui/button";
import {
  Table,
  TableBody,
  TableCell,
  TableHead,
  TableHeader,
  TableRow,
} from "@/components/ui/table";
import { DriverFormDialog } from "./driver-form-dialog";
import { DeleteDriverDialog } from "./delete-driver-dialog";
import { approveDriver } from "@/lib/actions/drivers";
import type { ManagedDriver } from "@/lib/queries/drivers";

type DialogState =
  | { kind: "none" }
  | { kind: "create" }
  | { kind: "edit"; driver: ManagedDriver }
  | { kind: "delete"; driver: ManagedDriver };

export function DriverList({
  fleetId,
  drivers,
}: {
  fleetId: string;
  drivers: ManagedDriver[];
}) {
  const [dialog, setDialog] = useState<DialogState>({ kind: "none" });
  const [approvingId, setApprovingId] = useState<string | null>(null);
  const [, startTransition] = useTransition();
  const router = useRouter();

  function closeDialog(open: boolean) {
    if (!open) setDialog({ kind: "none" });
  }

  function handleApprove(driver: ManagedDriver) {
    if (approvingId) return;
    setApprovingId(driver.id);
    startTransition(async () => {
      const result = await approveDriver({ id: driver.id });
      setApprovingId(null);
      if (!result.ok) {
        window.alert(`Failed: ${result.error}`);
        return;
      }
      router.refresh();
    });
  }

  return (
    <div className="space-y-4">
      <div className="flex items-center justify-between">
        <p className="text-sm text-muted-foreground">
          {drivers.length} driver{drivers.length === 1 ? "" : "s"} on this fleet
        </p>
        <Button onClick={() => setDialog({ kind: "create" })} size="sm">
          <Plus className="h-4 w-4 mr-1" />
          Add driver
        </Button>
      </div>

      {drivers.length === 0 ? (
        <div className="rounded-md border border-border bg-card p-12 text-center">
          <p className="text-sm text-muted-foreground">
            No drivers yet. Click <span className="font-medium">Add driver</span>{" "}
            to add the first one.
          </p>
        </div>
      ) : (
        <div className="rounded-md border border-border bg-card">
          <Table>
            <TableHeader>
              <TableRow>
                <TableHead>Name</TableHead>
                <TableHead>Vehicle</TableHead>
                <TableHead>Contact</TableHead>
                <TableHead>Added</TableHead>
                <TableHead className="w-[1%] text-right">Actions</TableHead>
              </TableRow>
            </TableHeader>
            <TableBody>
              {drivers.map((d) => (
                <TableRow key={d.id}>
                  <TableCell>
                    <div className="flex items-center gap-2">
                      <Link
                        href={`/drivers/${d.id}`}
                        className="font-medium hover:underline"
                      >
                        {d.name}
                      </Link>
                      {d.approval_status === "pending" && (
                        <span className="inline-flex items-center rounded-full border border-amber-500/30 bg-amber-500/10 px-2 py-0.5 text-[10px] font-medium text-amber-600">
                          Pending
                        </span>
                      )}
                    </div>
                  </TableCell>
                  <TableCell className="text-muted-foreground">
                    {fmtVehicleClass(d.vehicle_class)}
                  </TableCell>
                  <TableCell className="text-muted-foreground">
                    <div className="tabular-nums">{d.phone ?? "—"}</div>
                    {d.email && (
                      <div className="text-xs">{d.email}</div>
                    )}
                  </TableCell>
                  <TableCell className="text-muted-foreground tabular-nums">
                    {fmtRelativeDate(d.created_at)}
                  </TableCell>
                  <TableCell className="text-right">
                    <div className="inline-flex items-center gap-1">
                      {d.approval_status === "pending" && (
                        <Button
                          size="sm"
                          disabled={approvingId !== null}
                          onClick={() => handleApprove(d)}
                          title="Approve this self-registered driver"
                        >
                          {approvingId === d.id ? (
                            <Loader2 className="h-3.5 w-3.5 animate-spin" />
                          ) : (
                            <>
                              <CheckCircle2 className="h-3.5 w-3.5 mr-1" />
                              Approve
                            </>
                          )}
                        </Button>
                      )}
                      <Button
                        variant="ghost"
                        size="icon"
                        title="Edit driver"
                        onClick={() => setDialog({ kind: "edit", driver: d })}
                      >
                        <Pencil className="h-4 w-4" />
                      </Button>
                      <Button
                        variant="ghost"
                        size="icon"
                        title="Deactivate driver (trip history preserved)"
                        onClick={() => setDialog({ kind: "delete", driver: d })}
                      >
                        <Trash2 className="h-4 w-4 text-destructive" />
                      </Button>
                    </div>
                  </TableCell>
                </TableRow>
              ))}
            </TableBody>
          </Table>
        </div>
      )}

      {/* Dialogs — only mounted when their state is active so they
          unmount on close and reset their internal form state. */}
      {dialog.kind === "create" && (
        <DriverFormDialog
          open
          onOpenChange={closeDialog}
          mode="create"
          fleetId={fleetId}
        />
      )}
      {dialog.kind === "edit" && (
        <DriverFormDialog
          open
          onOpenChange={closeDialog}
          mode="edit"
          fleetId={fleetId}
          driver={dialog.driver}
        />
      )}
      {dialog.kind === "delete" && (
        <DeleteDriverDialog
          open
          onOpenChange={closeDialog}
          driver={dialog.driver}
        />
      )}
    </div>
  );
}

function fmtVehicleClass(cls: string | null | undefined): string {
  switch (cls) {
    case "car": return "Car";
    case "auto_rickshaw": return "Auto-rickshaw";
    case "school_van": return "School van";
    case "bus": return "Bus";
    default: return cls ?? "—";
  }
}

function fmtRelativeDate(iso: string): string {
  const ts = new Date(iso).getTime();
  if (Number.isNaN(ts)) return "—";
  const diffDays = Math.floor((Date.now() - ts) / (24 * 60 * 60 * 1000));
  if (diffDays === 0) return "today";
  if (diffDays === 1) return "yesterday";
  if (diffDays < 7) return `${diffDays}d ago`;
  return new Date(ts).toLocaleDateString(undefined, {
    day: "2-digit",
    month: "short",
    year: "numeric",
  });
}

// `MoreHorizontal` import retained for future row-overflow menu.
void MoreHorizontal;
