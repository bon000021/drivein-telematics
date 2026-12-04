"use client";

// Cross-fleet analytics charts — pure presentational, takes the
// pre-aggregated shape from loadAdminAnalytics. All four charts
// in one client component because Recharts needs the browser.
//
// Color palette is a small saffron-shifted ramp generated on the
// fly from fleet count — first fleet always gets the brand
// primary so the visual ties back to the rest of the dashboard.

import {
  Bar,
  BarChart,
  CartesianGrid,
  Cell,
  Legend,
  Pie,
  PieChart,
  ResponsiveContainer,
  Tooltip,
  XAxis,
  YAxis,
} from "recharts";

import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import type { AdminAnalytics } from "@/lib/queries/admin-analytics";

const PALETTE = [
  "#FF9500", // brand saffron
  "#6EA8FF", // muted blue
  "#30D158", // green
  "#FF453A", // red
  "#BF5AF2", // purple
  "#FFD60A", // yellow
  "#5E5CE6", // indigo
];

export function AnalyticsCharts({ data }: { data: AdminAnalytics }) {
  return (
    <div className="grid grid-cols-1 lg:grid-cols-2 gap-6">
      <DailyVolumeChart data={data} />
      <ScoreDistributionChart data={data} />
      <CrashRateChart data={data} />
      <VersionShareChart data={data} />
    </div>
  );
}

// ── Daily volume (stacked bar by fleet) ──────────────────────────

function DailyVolumeChart({ data }: { data: AdminAnalytics }) {
  return (
    <Card>
      <CardHeader className="pb-2">
        <CardTitle className="text-sm font-medium text-muted-foreground">
          Trips per day (last 30 days)
        </CardTitle>
      </CardHeader>
      <CardContent>
        <div className="h-64">
          <ResponsiveContainer width="100%" height="100%">
            <BarChart
              data={data.dailyVolume}
              margin={{ top: 8, right: 12, bottom: 0, left: -16 }}
            >
              <CartesianGrid
                stroke="hsl(var(--border))"
                strokeDasharray="3 3"
                vertical={false}
              />
              <XAxis
                dataKey="date"
                stroke="hsl(var(--muted-foreground))"
                tick={{ fontSize: 10 }}
                tickFormatter={(s: string) => s.slice(5)}
                tickLine={false}
              />
              <YAxis
                stroke="hsl(var(--muted-foreground))"
                tick={{ fontSize: 11 }}
                tickLine={false}
                width={36}
                allowDecimals={false}
              />
              <Tooltip
                contentStyle={tooltipStyle}
                labelStyle={tooltipLabelStyle}
              />
              {data.fleetNames.length > 1 && (
                <Legend wrapperStyle={{ fontSize: 11 }} />
              )}
              {data.fleetNames.map((name, i) => (
                <Bar
                  key={name}
                  dataKey={name}
                  stackId="trips"
                  fill={PALETTE[i % PALETTE.length]}
                  isAnimationActive={false}
                />
              ))}
            </BarChart>
          </ResponsiveContainer>
        </div>
      </CardContent>
    </Card>
  );
}

// ── Score distribution histogram ─────────────────────────────────

function ScoreDistributionChart({ data }: { data: AdminAnalytics }) {
  return (
    <Card>
      <CardHeader className="pb-2">
        <CardTitle className="text-sm font-medium text-muted-foreground">
          Score distribution (last 30 days, {data.sampleSize} trips)
        </CardTitle>
      </CardHeader>
      <CardContent>
        <div className="h-64">
          <ResponsiveContainer width="100%" height="100%">
            <BarChart
              data={data.scoreDistribution}
              margin={{ top: 8, right: 12, bottom: 0, left: -16 }}
            >
              <CartesianGrid
                stroke="hsl(var(--border))"
                strokeDasharray="3 3"
                vertical={false}
              />
              <XAxis
                dataKey="bucket"
                stroke="hsl(var(--muted-foreground))"
                tick={{ fontSize: 10 }}
                tickLine={false}
              />
              <YAxis
                stroke="hsl(var(--muted-foreground))"
                tick={{ fontSize: 11 }}
                tickLine={false}
                width={36}
                allowDecimals={false}
              />
              <Tooltip
                contentStyle={tooltipStyle}
                labelStyle={tooltipLabelStyle}
              />
              <Bar
                dataKey="count"
                fill="hsl(var(--primary))"
                isAnimationActive={false}
              />
            </BarChart>
          </ResponsiveContainer>
        </div>
      </CardContent>
    </Card>
  );
}

// ── Crash rate per 1000 trips per fleet ──────────────────────────

function CrashRateChart({ data }: { data: AdminAnalytics }) {
  const rows = data.crashRates.filter((r) => r.total_trips > 0);
  return (
    <Card>
      <CardHeader className="pb-2">
        <CardTitle className="text-sm font-medium text-muted-foreground">
          Crash rate per 1,000 trips (last 30 days)
        </CardTitle>
      </CardHeader>
      <CardContent>
        {rows.length === 0 ? (
          <div className="h-64 grid place-items-center text-sm text-muted-foreground">
            No trips in the window.
          </div>
        ) : (
          <div className="h-64">
            <ResponsiveContainer width="100%" height="100%">
              <BarChart
                data={rows}
                layout="vertical"
                margin={{ top: 8, right: 12, bottom: 0, left: 16 }}
              >
                <CartesianGrid
                  stroke="hsl(var(--border))"
                  strokeDasharray="3 3"
                  horizontal={false}
                />
                <XAxis
                  type="number"
                  stroke="hsl(var(--muted-foreground))"
                  tick={{ fontSize: 11 }}
                  tickLine={false}
                />
                <YAxis
                  type="category"
                  dataKey="fleet_name"
                  stroke="hsl(var(--muted-foreground))"
                  tick={{ fontSize: 11 }}
                  tickLine={false}
                  width={120}
                />
                <Tooltip
                  contentStyle={tooltipStyle}
                  labelStyle={tooltipLabelStyle}
                  formatter={(v: unknown) => {
                    const n = typeof v === "number" ? v : Number(v);
                    return Number.isFinite(n)
                      ? `${n.toFixed(1)} per 1,000 trips`
                      : String(v);
                  }}
                />
                <Bar
                  dataKey="rate_per_1000"
                  fill="hsl(var(--score-bad))"
                  isAnimationActive={false}
                />
              </BarChart>
            </ResponsiveContainer>
          </div>
        )}
      </CardContent>
    </Card>
  );
}

// ── App version adoption (pie) ───────────────────────────────────

function VersionShareChart({ data }: { data: AdminAnalytics }) {
  return (
    <Card>
      <CardHeader className="pb-2">
        <CardTitle className="text-sm font-medium text-muted-foreground">
          App version adoption (last 30 days)
        </CardTitle>
      </CardHeader>
      <CardContent>
        {data.versionDistribution.length === 0 ? (
          <div className="h-64 grid place-items-center text-sm text-muted-foreground">
            No trips in the window.
          </div>
        ) : (
          <div className="h-64">
            <ResponsiveContainer width="100%" height="100%">
              <PieChart>
                <Pie
                  data={data.versionDistribution}
                  dataKey="count"
                  nameKey="version"
                  outerRadius={80}
                  isAnimationActive={false}
                  label={(props: { name?: string; value?: number }) =>
                    `${props.name ?? ""} (${props.value ?? 0})`
                  }
                >
                  {data.versionDistribution.map((_, i) => (
                    <Cell
                      key={i}
                      fill={PALETTE[i % PALETTE.length]}
                    />
                  ))}
                </Pie>
                <Tooltip
                  contentStyle={tooltipStyle}
                  labelStyle={tooltipLabelStyle}
                />
              </PieChart>
            </ResponsiveContainer>
          </div>
        )}
      </CardContent>
    </Card>
  );
}

// ── shared style helpers ─────────────────────────────────────────

const tooltipStyle = {
  background: "hsl(var(--card))",
  border: "1px solid hsl(var(--border))",
  borderRadius: 8,
  fontSize: 12,
};
const tooltipLabelStyle = { color: "hsl(var(--foreground))" };
