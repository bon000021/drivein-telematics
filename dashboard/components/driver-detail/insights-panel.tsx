// Coaching insights panel. Renders the priority-sorted list of
// CoachingInsight strings produced by summarizeForDriver() — same
// data the phone app shows the driver, just labelled for a fleet
// manager's frame of reference ("Driver's score is improving"
// instead of "Your driving is improving" — the wording differences
// are baked into trends.ts).
//
// Color band by priority:
//   * 100+ alerts (red)
//   * 50-99 noteworthy (amber)
//   * <50   ambient (muted)

import { AlertTriangle, Info, TrendingUp } from "lucide-react";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import type { CoachingInsight } from "@/lib/intelligence/trends";
import { cn } from "@/lib/utils";

export function InsightsPanel({ insights }: { insights: CoachingInsight[] }) {
  return (
    <Card>
      <CardHeader className="pb-2">
        <CardTitle className="text-sm font-medium text-muted-foreground">
          Coaching insights
        </CardTitle>
      </CardHeader>
      <CardContent>
        {insights.length === 0 ? (
          <p className="text-sm text-muted-foreground">
            Not enough trip data yet to surface insights. They appear
            once the driver has a handful of trips in the last 30 days.
          </p>
        ) : (
          <ul className="space-y-3">
            {insights.slice(0, 5).map((insight, i) => (
              <InsightRow key={i} insight={insight} />
            ))}
          </ul>
        )}
      </CardContent>
    </Card>
  );
}

function InsightRow({ insight }: { insight: CoachingInsight }) {
  // Visual treatment by priority band.
  const { Icon, accentClass, accentBgClass } = visualForPriority(
    insight.priority,
  );
  return (
    <li className="flex gap-3">
      <div
        className={cn(
          "shrink-0 mt-0.5 h-8 w-8 rounded-md grid place-items-center",
          accentBgClass,
        )}
      >
        <Icon className={cn("h-4 w-4", accentClass)} />
      </div>
      <div className="min-w-0">
        <div className="text-sm font-medium leading-tight">
          {insight.headline}
        </div>
        {insight.detail && (
          <div className="text-xs text-muted-foreground mt-0.5 leading-relaxed">
            {insight.detail}
          </div>
        )}
      </div>
    </li>
  );
}

function visualForPriority(p: number) {
  if (p >= 100) {
    return {
      Icon: AlertTriangle,
      accentClass: "text-[color:hsl(var(--score-bad))]",
      accentBgClass: "bg-[color:hsl(var(--score-bad))]/10",
    };
  }
  if (p >= 50) {
    return {
      Icon: TrendingUp,
      accentClass: "text-[color:hsl(var(--score-warn))]",
      accentBgClass: "bg-[color:hsl(var(--score-warn))]/10",
    };
  }
  return {
    Icon: Info,
    accentClass: "text-muted-foreground",
    accentBgClass: "bg-muted",
  };
}
