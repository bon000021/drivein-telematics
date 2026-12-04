"use client";

// Invite-a-driver dialog (migration 018). Two phases in one dialog:
//   1. form — name + phone, submits to the createInvite server action
//   2. code — shows the generated code ONCE, with a copy button.
// The code is unrecoverable after close (only its hash is stored),
// so the dialog says that in as many words.

import { useState, useTransition } from "react";
import { Check, Copy } from "lucide-react";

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

import { createInvite } from "@/lib/actions/invites";

export function InviteDriverDialog({
  open,
  onOpenChange,
  fleetId,
}: {
  open: boolean;
  onOpenChange: (open: boolean) => void;
  fleetId: string;
}) {
  const [name, setName] = useState("");
  const [phone, setPhone] = useState("");
  const [error, setError] = useState<string | null>(null);
  const [issued, setIssued] = useState<{
    code: string;
    expiresAt: string;
  } | null>(null);
  const [copied, setCopied] = useState(false);
  const [pending, startTransition] = useTransition();

  function onSubmit(e: React.FormEvent<HTMLFormElement>) {
    e.preventDefault();
    setError(null);
    startTransition(async () => {
      const result = await createInvite({ fleetId, name, phone });
      if (!result.ok) {
        setError(result.error);
        return;
      }
      setIssued({ code: result.code, expiresAt: result.expiresAt });
    });
  }

  async function copyCode() {
    if (!issued) return;
    await navigator.clipboard.writeText(issued.code);
    setCopied(true);
    setTimeout(() => setCopied(false), 1500);
  }

  return (
    <Dialog open={open} onOpenChange={onOpenChange}>
      <DialogContent>
        {issued === null ? (
          <form onSubmit={onSubmit}>
            <DialogHeader>
              <DialogTitle>Invite driver</DialogTitle>
              <DialogDescription>
                Creates a single-use code for this specific driver. They
                enter it in the app after the fleet code, and join
                pre-approved under the name you set here.
              </DialogDescription>
            </DialogHeader>

            <div className="space-y-4 py-4">
              <div className="space-y-1.5">
                <Label htmlFor="invite-name">Name</Label>
                <Input
                  id="invite-name"
                  value={name}
                  onChange={(e) => setName(e.target.value)}
                  placeholder="Full name"
                  required
                  disabled={pending}
                  autoFocus
                />
              </div>

              <div className="space-y-1.5">
                <Label htmlFor="invite-phone">Phone</Label>
                <Input
                  id="invite-phone"
                  value={phone}
                  onChange={(e) => setPhone(e.target.value)}
                  placeholder="+91 98765 43210"
                  required
                  disabled={pending}
                  inputMode="tel"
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
                {pending ? "Creating…" : "Create invite"}
              </Button>
            </DialogFooter>
          </form>
        ) : (
          <>
            <DialogHeader>
              <DialogTitle>Invite code for {name.trim()}</DialogTitle>
              <DialogDescription>
                Share this code with {name.trim()} directly (in person or
                WhatsApp). It works once and expires{" "}
                {new Date(issued.expiresAt).toLocaleDateString(undefined, {
                  day: "2-digit",
                  month: "short",
                })}
                . <span className="font-medium">It can&apos;t be shown
                again</span> — if it&apos;s lost, revoke it and create a
                new one.
              </DialogDescription>
            </DialogHeader>

            <div className="py-6 flex items-center justify-center gap-3">
              <span className="font-mono text-3xl tracking-[0.3em] font-semibold">
                {issued.code}
              </span>
              <Button
                variant="outline"
                size="icon"
                onClick={copyCode}
                title="Copy code"
              >
                {copied ? (
                  <Check className="h-4 w-4 text-green-600" />
                ) : (
                  <Copy className="h-4 w-4" />
                )}
              </Button>
            </div>

            <DialogFooter>
              <Button onClick={() => onOpenChange(false)}>Done</Button>
            </DialogFooter>
          </>
        )}
      </DialogContent>
    </Dialog>
  );
}
