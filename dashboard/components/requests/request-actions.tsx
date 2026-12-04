"use client";

// Approve / Reject buttons on a pending deletion request row. Calls
// the server actions in dashboard/lib/actions/deletion-requests.ts.
// The server action handles auth + audit + revalidation; this is a
// tiny client component because the buttons need to call the action
// with a useTransition pending state.

import { useTransition } from "react";
import { useRouter } from "next/navigation";
import { Loader2 } from "lucide-react";

import { Button } from "@/components/ui/button";
import {
  approveDeletionRequest,
  rejectDeletionRequest,
} from "@/lib/actions/deletion-requests";

export function RequestActions({ requestId }: { requestId: string }) {
  const [isPending, startTransition] = useTransition();
  const router = useRouter();

  function handle(verb: "approve" | "reject") {
    if (isPending) return;
    if (verb === "approve") {
      const confirmed = window.confirm(
        "Approve this request? The trip will be permanently deleted. This cannot be undone.",
      );
      if (!confirmed) return;
    }
    startTransition(async () => {
      const result =
        verb === "approve"
          ? await approveDeletionRequest({ id: requestId })
          : await rejectDeletionRequest({ id: requestId });
      if (!result.ok) {
        window.alert(`Failed: ${result.error}`);
        return;
      }
      router.refresh();
    });
  }

  return (
    <div className="flex items-center gap-2">
      <Button
        size="sm"
        variant="outline"
        disabled={isPending}
        onClick={() => handle("reject")}
      >
        {isPending ? <Loader2 className="h-3 w-3 animate-spin" /> : "Reject"}
      </Button>
      <Button
        size="sm"
        disabled={isPending}
        onClick={() => handle("approve")}
      >
        {isPending ? <Loader2 className="h-3 w-3 animate-spin" /> : "Approve"}
      </Button>
    </div>
  );
}
