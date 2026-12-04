// Per-trip stat block. Right-side companion to the score header.
// Same facts that appear on the phone's trip-summary screen.

import { Card, CardContent } from "@/components/ui/card";

export function TripStats({
  startedAt,
  endedAt,
  distanceKm,
  durationSeconds,
  maxSpeedKmh,
  vehicleClass,
  counts,
}: {
  startedAt: string;
  endedAt: string;
  distanceKm: number | null;
  durationSeconds: number | null;
  maxSpeedKmh: number | null;
  vehicleClass: string | null;
  counts: Record<string, number> | null;
}) {
  const stats: Array<{ label: string; value: string }> = [
    { label: "When", value: fmtFullDate(startedAt) },
    { label: "Duration", value: fmtDuration(durationSeconds) },
    { label: "Distance", value: distanceKm === null ? "—" : `${distanceKm.toFixed(1)} km` },
    { label: "Top speed", value: maxSpeedKmh === null ? "—" : `${Math.round(maxSpeedKmh)} km/h` },
    { label: "Vehicle", value: fmtVehicleClass(vehicleClass) },
    { label: "Harsh brakes", value: `${counts?.brake ?? 0}` },
    { label: "Harsh accel", value: `${counts?.accel ?? 0}` },
    { label: "Sharp turns", value: `${counts?.turn ?? 0}` },
    { label: "Crashes", value: `${counts?.crash ?? 0}` },
    { label: "Speeding (sec)", value: `${counts?.speeding_seconds ?? 0}` },
  ];

  return (
    <Card>
      <CardContent className="p-6">
        <dl className="grid grid-cols-2 gap-x-6 gap-y-3">
          {stats.map(({ label, value }) => (
            <div key={label}>
              <dt className="text-xs text-muted-foreground">{label}</dt>
              <dd className="text-sm font-medium mt-0.5">{value}</dd>
            </div>
          ))}
        </dl>
        <p className="text-xs text-muted-foreground mt-4">
          Ended {fmtFullDate(endedAt)}
        </p>
      </CardContent>
    </Card>
  );
}

function fmtFullDate(iso: string): string {
  const d = new Date(iso);
  if (Number.isNaN(d.getTime())) return "—";
  return d.toLocaleString(undefined, {
    weekday: "short",
    day: "2-digit",
    month: "short",
    hour: "2-digit",
    minute: "2-digit",
  });
}

function fmtDuration(sec: number | null): string {
  if (sec === null) return "—";
  const m = Math.floor(sec / 60);
  const s = Math.round(sec % 60);
  if (m === 0) return `${s}s`;
  if (m < 60) return `${m}m ${s}s`;
  const h = Math.floor(m / 60);
  return `${h}h ${m % 60}m`;
}

function fmtVehicleClass(cls: string | null): string {
  switch (cls) {
    case "car": return "Car";
    case "auto_rickshaw": return "Auto-rickshaw";
    case "school_van": return "School van";
    case "bus": return "Bus";
    default: return cls ?? "—";
  }
}
