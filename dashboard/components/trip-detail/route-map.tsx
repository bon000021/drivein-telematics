"use client";

// Trip-route map: the polyline (from `trips.route_polyline`) + a
// pin per harsh event from `trips.events`. Same Leaflet + OSM
// stack as the driver-detail event map, just bigger and with the
// route layer added.
//
// Dynamic import for the Leaflet-touching impl, same reason as
// event-locations-map.tsx — Leaflet reads `window` at import
// time and crashes SSR.

import { useEffect, useState } from "react";
import { Card, CardContent, CardHeader, CardTitle } from "@/components/ui/card";
import type { TripDetailEvent } from "@/lib/queries/trip-detail";

type ImplProps = {
  polyline: string | null;
  events: TripDetailEvent[];
};

export function RouteMap({ polyline, events }: ImplProps) {
  const [MapImpl, setMapImpl] = useState<React.ComponentType<ImplProps> | null>(
    null,
  );

  useEffect(() => {
    let cancelled = false;
    (async () => {
      const mod = await import("./route-map-impl");
      if (!cancelled) setMapImpl(() => mod.RouteMapImpl);
    })();
    return () => { cancelled = true; };
  }, []);

  const eventCount = events.filter((e) => e.lat !== null && e.lng !== null && e.kept).length;

  return (
    <Card>
      <CardHeader className="pb-2">
        <CardTitle className="text-sm font-medium text-muted-foreground">
          Route
          {eventCount > 0 && (
            <span className="ml-2 text-xs">
              · {eventCount} harsh event{eventCount === 1 ? "" : "s"}
            </span>
          )}
        </CardTitle>
      </CardHeader>
      <CardContent>
        <div className="h-[28rem] rounded-md overflow-hidden border border-border">
          {!polyline && events.every((e) => e.lat === null || e.lng === null) ? (
            <div className="h-full grid place-items-center text-sm text-muted-foreground">
              No route or location data for this trip.
            </div>
          ) : MapImpl ? (
            <MapImpl polyline={polyline} events={events} />
          ) : (
            <div className="h-full grid place-items-center text-xs text-muted-foreground">
              Loading map…
            </div>
          )}
        </div>
      </CardContent>
    </Card>
  );
}
