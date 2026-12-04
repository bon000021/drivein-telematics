"use client";

// SWR hook that polls the Overview data on the client after
// hydration. Two key bits:
//
//   1. `fallbackData` is the server-rendered snapshot — SWR uses it
//      for the first render, then refetches on schedule. Without it,
//      we'd flash a loading skeleton on every page mount.
//   2. `refreshInterval` + `revalidateOnFocus` give us the
//      "polling + refetch when the user returns to the tab"
//      behaviour from the M2 planning conversation. 30s is the
//      sweet spot — fast enough to feel live, slow enough to not
//      burn Supabase request budget.

import useSWR from "swr";
import { createSupabaseBrowserClient } from "@/lib/supabase/client";
import { loadOverview, type OverviewData } from "@/lib/queries/overview";

const REFRESH_INTERVAL_MS = 30_000;

export function useOverview(fleetId: string, initialData: OverviewData) {
  return useSWR<OverviewData>(
    ["overview", fleetId],
    async () => {
      const supabase = createSupabaseBrowserClient();
      return await loadOverview(supabase, fleetId);
    },
    {
      fallbackData: initialData,
      refreshInterval: REFRESH_INTERVAL_MS,
      revalidateOnFocus: true,
      revalidateOnReconnect: true,
      // Don't refetch on every component mount — the page-level
      // render already supplied the data, and SWR's own timer will
      // bring it in within 30s if it's stale.
      revalidateOnMount: false,
    },
  );
}
