// Score-band display helpers — keep them in one place so the KPI
// tile, driver table, and any future score badges use the same
// thresholds and colors.
//
// Bands match the phone app's accent colours and the colour
// variables defined in app/globals.css (--score-good / warn / bad).

export type ScoreBand = "good" | "warn" | "bad" | "unknown";

export function scoreBand(score: number | null | undefined): ScoreBand {
  if (score === null || score === undefined || Number.isNaN(score)) {
    return "unknown";
  }
  if (score >= 80) return "good";
  if (score >= 60) return "warn";
  return "bad";
}

/// Tailwind text-color class for a score. Used as a single class
/// on the displayed number; the underlying CSS custom property is
/// defined in globals.css.
export function scoreTextClass(score: number | null | undefined): string {
  switch (scoreBand(score)) {
    case "good":
      return "text-[color:hsl(var(--score-good))]";
    case "warn":
      return "text-[color:hsl(var(--score-warn))]";
    case "bad":
      return "text-[color:hsl(var(--score-bad))]";
    case "unknown":
    default:
      return "text-muted-foreground";
  }
}

/// Format a score for display. null/NaN → em dash so empty cells
/// don't look like "0".
export function fmtScore(score: number | null | undefined): string {
  if (score === null || score === undefined || Number.isNaN(score)) {
    return "—";
  }
  return Math.round(score).toString();
}
