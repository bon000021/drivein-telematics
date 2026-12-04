"use client";

// Manager-only control for excluding / restoring a trip. Renders
// inline above the score header on the per-trip detail page.
//
// Two states:
//   - Not excluded → small "Exclude from scoring" button (with a
//                    confirm prompt asking for an optional reason).
//   - Excluded     → amber banner with the reason + a Restore button.
//
// Calls the excludeTrip / unexcludeTrip server actions. The page is
// server-rendered with `dynamic = 'force-dynamic'` at the route level
// so router.refresh() shows the new state immediately.

import { useTransition } from "react";
import { useRouter } from "next/navigation";
import { EyeOff, Loader2, RotateCcw } from "lucide-react";

import { Button } from "@/components/ui/button";
import { excludeTrip, unexcludeTrip } from "@/lib/actions/exclude-trip";

export function ExclusionBar({
  tripId,
  excludedAt,
  exclusionReason,
}: {
  tripId: string;
  excludedAt: string | null;
  exclusionReason: string | null;
}) {
  const [isPending, startTransition] = useTransition();
  const router = useRouter();

  function handleExclude() {
    if (isPending) return;
    // window.prompt gives us a reason input with no extra UI work.
    // Empty/cancel → no exclusion. A reason is optional per the
    // server action but encouraged.
    const reason = window.prompt(
      "Exclude this trip from scoring?\n\nOptional: reason (e.g. \"family member driving\", \"phone in pocket\")",
    );
    if (reason === null) return; // user cancelled
    startTransition(async () => {
      const result = await excludeTrip({ tripId, reason: reason || undefined });
      if (!result.ok) {
        window.alert(`Failed: ${result.error}`);
        return;
      }
      router.refresh();
    });
  }

  function handleRestore() {
    if (isPending) return;
    const confirmed = window.confirm(
      "Restore this trip? It will count toward the driver's score again.",
    );
    if (!confirmed) return;
    startTransition(async () => {
      const result = await unexcludeTrip({ tripId });
      if (!result.ok) {
        window.alert(`Failed: ${result.error}`);
        return;
      }
      router.refresh();
    });
  }

  if (excludedAt) {
    return (
      <div className="rounded-md border border-amber-500/30 bg-amber-500/10 px-4 py-3 flex items-start gap-3">
        <EyeOff className="h-4 w-4 text-amber-600 mt-0.5 shrink-0" />
        <div className="min-w-0 flex-1">
          <div className="text-sm font-medium text-amber-700">
            Excluded from scoring
          </div>
          <div className="text-xs text-amber-700/80 mt-0.5">
            {exclusionReason
              ? `Reason: ${exclusionReason}`
              : "No reason recorded."}
            {" · "}This trip doesn&apos;t count toward the driver&apos;s
            average or appear in their trip list.
          </div>
        </div>
        <Button
          size="sm"
          variant="outline"
          disabled={isPending}
          onClick={handleRestore}
          className="shrink-0"
        >
          {isPending ? (
            <Loader2 className="h-3 w-3 animate-spin" />
          ) : (
            <>
              <RotateCcw className="h-3 w-3 mr-1" />
              Restore
            </>
          )}
        </Button>
      </div>
    );
  }

  return (
    <div className="flex justify-end">
      <Button
        size="sm"
        variant="ghost"
        disabled={isPending}
        onClick={handleExclude}
        className="text-muted-foreground hover:text-foreground"
      >
        {isPending ? (
          <Loader2 className="h-3 w-3 animate-spin" />
        ) : (
          <>
            <EyeOff className="h-3 w-3 mr-1" />
            Exclude from scoring
          </>
        )}
      </Button>
    </div>
  );
}
