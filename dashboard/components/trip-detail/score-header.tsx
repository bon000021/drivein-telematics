// Big score number + the 4 subscore breakdown bars. Mirror of the
// phone app's trip-summary score header so the fleet manager sees
// exactly what the driver saw.

import { Card, CardContent } from "@/components/ui/card";
import { fmtScore, scoreTextClass } from "@/lib/scoring";
import { cn } from "@/lib/utils";

type Subs = {
  smoothness?: number;
  speed?: number;
  context?: number;
  consistency?: number;
};

export function ScoreHeader({
  score,
  subscores,
}: {
  score: number;
  subscores: Subs | null;
}) {
  const subs: Array<{ label: string; value: number | undefined }> = [
    { label: "Smoothness", value: subscores?.smoothness },
    { label: "Speed", value: subscores?.speed },
    { label: "Context", value: subscores?.context },
    { label: "Consistency", value: subscores?.consistency },
  ];

  return (
    <Card>
      <CardContent className="p-6">
        <div className="flex items-start gap-6">
          {/* Big score */}
          <div className="shrink-0">
            <div className={cn("text-6xl font-bold tabular-nums leading-none", scoreTextClass(score))}>
              {fmtScore(score)}
            </div>
            <div className="text-xs text-muted-foreground mt-2">
              Trip score
            </div>
          </div>

          {/* 4 subscore bars */}
          <div className="flex-1 space-y-3">
            {subs.map(({ label, value }) => (
              <SubscoreBar key={label} label={label} value={value} />
            ))}
          </div>
        </div>
      </CardContent>
    </Card>
  );
}

function SubscoreBar({
  label,
  value,
}: {
  label: string;
  value: number | undefined;
}) {
  const pct = typeof value === "number" ? Math.max(0, Math.min(100, value)) : 0;
  const has = typeof value === "number";
  return (
    <div>
      <div className="flex items-baseline justify-between mb-1">
        <span className="text-xs font-medium text-muted-foreground">
          {label}
        </span>
        <span
          className={cn(
            "text-sm font-medium tabular-nums",
            has ? scoreTextClass(value) : "text-muted-foreground",
          )}
        >
          {fmtScore(value)}
        </span>
      </div>
      <div className="h-1.5 bg-muted rounded-full overflow-hidden">
        {has && (
          <div
            className={cn(
              "h-full transition-all",
              pct >= 80
                ? "bg-[color:hsl(var(--score-good))]"
                : pct >= 60
                  ? "bg-[color:hsl(var(--score-warn))]"
                  : "bg-[color:hsl(var(--score-bad))]",
            )}
            style={{ width: `${pct}%` }}
          />
        )}
      </div>
    </div>
  );
}
