// Three KPI tiles at the top of the Overview page. Pure
// presentational component — the page provides the values.
//
// Tiles:
//   1. Trips this week        (count, last 7 days)
//   2. Active drivers / total (>=1 trip in 7d / fleet roster size)
//   3. Fleet avg score (7d)   (mean of trip scores, colour-coded)

import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import { fmtScore, scoreTextClass } from "@/lib/scoring";
import type { OverviewKpis } from "@/lib/queries/overview";
import { cn } from "@/lib/utils";

export function KpiTiles({ kpis }: { kpis: OverviewKpis }) {
  return (
    <div className="grid grid-cols-1 md:grid-cols-3 gap-4">
      <Tile
        label="Trips this week"
        value={kpis.tripsThisWeek.toString()}
        sub="last 7 days"
      />
      <Tile
        label="Active drivers"
        value={`${kpis.activeDriversCount}`}
        sub={
          kpis.totalDrivers > 0
            ? `of ${kpis.totalDrivers} on the roster`
            : "no drivers yet"
        }
      />
      <Tile
        label="Fleet average score"
        value={fmtScore(kpis.fleetAvgScore7d)}
        valueClass={scoreTextClass(kpis.fleetAvgScore7d)}
        sub="last 7 days"
      />
    </div>
  );
}

function Tile({
  label,
  value,
  sub,
  valueClass,
}: {
  label: string;
  value: string;
  sub: string;
  valueClass?: string;
}) {
  return (
    <Card>
      <CardHeader className="pb-2">
        <CardTitle className="text-sm font-medium text-muted-foreground">
          {label}
        </CardTitle>
      </CardHeader>
      <CardContent>
        <div className={cn("text-3xl font-semibold", valueClass)}>{value}</div>
        <div className="text-xs text-muted-foreground mt-1">{sub}</div>
      </CardContent>
    </Card>
  );
}
