"use client";

// Score trajectory line chart for the driver's last 30 days of trips.
//
// Recharts handles the responsive container + line rendering. Y axis
// pinned to 0-100 so a single-bad-trip outlier doesn't visually
// dominate. X axis shows dates in the user's locale.

import {
  CartesianGrid,
  Line,
  LineChart,
  ResponsiveContainer,
  Tooltip,
  XAxis,
  YAxis,
} from "recharts";

import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import type { DriverDetailTrip } from "@/lib/queries/driver-detail";

export function ScoreChart({ trips }: { trips: DriverDetailTrip[] }) {
  // Trips arrive newest-first; chart wants oldest-first so the line
  // reads left-to-right as time advancing.
  const data = [...trips]
    .reverse()
    .map((t) => ({
      // Recharts category-axis tick label.
      label: new Date(t.started_at).toLocaleDateString(undefined, {
        day: "2-digit",
        month: "short",
      }),
      score: t.score,
      // Preserved for tooltip; not plotted directly.
      tripId: t.trip_id,
      startedAt: t.started_at,
    }));

  if (data.length === 0) {
    return (
      <Card>
        <CardHeader className="pb-2">
          <CardTitle className="text-sm font-medium text-muted-foreground">
            Score trajectory (last 30 days)
          </CardTitle>
        </CardHeader>
        <CardContent>
          <div className="h-48 flex items-center justify-center text-sm text-muted-foreground">
            No trips in the last 30 days.
          </div>
        </CardContent>
      </Card>
    );
  }

  return (
    <Card>
      <CardHeader className="pb-2">
        <CardTitle className="text-sm font-medium text-muted-foreground">
          Score trajectory ({data.length} trip{data.length === 1 ? "" : "s"},
          last 30 days)
        </CardTitle>
      </CardHeader>
      <CardContent>
        <div className="h-56">
          <ResponsiveContainer width="100%" height="100%">
            <LineChart
              data={data}
              margin={{ top: 8, right: 12, bottom: 0, left: -16 }}
            >
              <CartesianGrid
                stroke="hsl(var(--border))"
                strokeDasharray="3 3"
                vertical={false}
              />
              <XAxis
                dataKey="label"
                stroke="hsl(var(--muted-foreground))"
                tick={{ fontSize: 11 }}
                tickLine={false}
              />
              <YAxis
                domain={[0, 100]}
                stroke="hsl(var(--muted-foreground))"
                tick={{ fontSize: 11 }}
                tickLine={false}
                width={36}
              />
              <Tooltip
                contentStyle={{
                  background: "hsl(var(--card))",
                  border: "1px solid hsl(var(--border))",
                  borderRadius: 8,
                  fontSize: 12,
                }}
                labelStyle={{ color: "hsl(var(--foreground))" }}
              />
              <Line
                type="monotone"
                dataKey="score"
                stroke="hsl(var(--primary))"
                strokeWidth={2}
                dot={{ r: 3, fill: "hsl(var(--primary))" }}
                activeDot={{ r: 5 }}
                isAnimationActive={false}
              />
            </LineChart>
          </ResponsiveContainer>
        </div>
      </CardContent>
    </Card>
  );
}
