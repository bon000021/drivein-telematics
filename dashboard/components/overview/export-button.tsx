"use client";

// "Download CSV" dropdown next to the Overview page title. Pick a
// date range, click → browser saves the file via the
// /api/exports/trips route handler. No fetch ceremony — a plain
// anchor with `download` is the simplest thing that works, and
// the browser's native save dialog UX beats anything we'd build.

import { Download } from "lucide-react";

import { Button } from "@/components/ui/button";
import {
  Select,
  SelectContent,
  SelectItem,
  SelectTrigger,
  SelectValue,
} from "@/components/ui/select";
import { useState } from "react";

type Range = "7d" | "30d" | "90d" | "all";

export function ExportButton({ fleetId }: { fleetId: string }) {
  const [range, setRange] = useState<Range>("30d");
  const href = `/api/exports/trips?range=${range}&fleet=${encodeURIComponent(fleetId)}`;

  return (
    <div className="flex items-center gap-2">
      <Select value={range} onValueChange={(v) => setRange(v as Range)}>
        <SelectTrigger className="h-9 w-36">
          <SelectValue />
        </SelectTrigger>
        <SelectContent>
          <SelectItem value="7d">Last 7 days</SelectItem>
          <SelectItem value="30d">Last 30 days</SelectItem>
          <SelectItem value="90d">Last 90 days</SelectItem>
          <SelectItem value="all">All time</SelectItem>
        </SelectContent>
      </Select>
      <Button asChild size="sm">
        <a href={href} download>
          <Download className="h-4 w-4 mr-1" />
          Download CSV
        </a>
      </Button>
    </div>
  );
}
