// /admin/analytics — cross-fleet analytics charts. Admin-only.

import { notFound } from "next/navigation";

import { createSupabaseServerClient } from "@/lib/supabase/server";
import { loadViewer } from "@/lib/auth/viewer";
import { loadAdminAnalytics } from "@/lib/queries/admin-analytics";
import { AnalyticsCharts } from "@/components/admin/analytics-charts";

export default async function AdminAnalyticsPage() {
  const viewer = await loadViewer();
  if (!viewer?.isDriveInAdmin) notFound();

  const supabase = await createSupabaseServerClient();
  const data = await loadAdminAnalytics(supabase);

  return (
    <div className="p-6 md:p-8 space-y-6 max-w-7xl mx-auto">
      <header className="space-y-1">
        <p className="text-xs uppercase tracking-wide text-muted-foreground">
          DriveIn admin
        </p>
        <h1 className="text-2xl font-semibold tracking-tight">Analytics</h1>
        <p className="text-sm text-muted-foreground">
          Last 30 days · {data.sampleSize} trip
          {data.sampleSize === 1 ? "" : "s"} across {data.fleetNames.length}{" "}
          fleet{data.fleetNames.length === 1 ? "" : "s"}.
        </p>
      </header>

      {data.sampleSize === 0 ? (
        <div className="rounded-md border border-border bg-card p-12 text-center text-sm text-muted-foreground">
          No trips uploaded in the last 30 days. Charts populate once
          data starts flowing in.
        </div>
      ) : (
        <AnalyticsCharts data={data} />
      )}
    </div>
  );
}
