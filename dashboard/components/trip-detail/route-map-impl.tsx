"use client";

// Leaflet-touching half of the trip route map. Renders the polyline
// + start/end markers + a pin per harsh event.

import { useEffect } from "react";
import L from "leaflet";
import {
  MapContainer,
  Marker,
  Polyline,
  Popup,
  TileLayer,
  useMap,
} from "react-leaflet";

import "leaflet/dist/leaflet.css";

import { decodePolyline, type LatLng } from "@/lib/polyline";
import type { TripDetailEvent } from "@/lib/queries/trip-detail";

type Props = {
  polyline: string | null;
  events: TripDetailEvent[];
};

function eventPin(type: string, kept: boolean) {
  // Filtered (non-kept) events render as a smaller, hollow pin so
  // managers can see what was logged but not counted.
  const colour =
    type === "TURN" ? "#FF9F0A" : type === "CRASH" ? "#7C0A02" : "#FF453A";
  const size = kept ? 14 : 10;
  const fill = kept ? colour : "white";
  const html = `<div style="
    width: ${size}px;
    height: ${size}px;
    border-radius: 50%;
    background: ${fill};
    border: 2px solid ${colour};
    box-shadow: 0 1px 3px rgba(0,0,0,0.3);
  "></div>`;
  return L.divIcon({
    className: "drivein-event-pin",
    html,
    iconSize: [size, size],
    iconAnchor: [size / 2, size / 2],
  });
}

function endpointPin(label: "Start" | "End") {
  const colour = label === "Start" ? "#30D158" : "#FF453A";
  const html = `<div style="
    width: 18px;
    height: 18px;
    border-radius: 50%;
    background: ${colour};
    border: 3px solid white;
    box-shadow: 0 1px 4px rgba(0,0,0,0.4);
  "></div>`;
  return L.divIcon({
    className: "drivein-endpoint-pin",
    html,
    iconSize: [18, 18],
    iconAnchor: [9, 9],
  });
}

export function RouteMapImpl({ polyline, events }: Props) {
  const route: LatLng[] = polyline ? decodePolyline(polyline) : [];
  const pinnedEvents = events.filter(
    (e) => e.lat !== null && e.lng !== null,
  );

  // Compute bounds across route + events so the map fits everything.
  const allPoints: Array<[number, number]> = [
    ...route.map((p) => [p.lat, p.lng] as [number, number]),
    ...pinnedEvents.map((e) => [e.lat!, e.lng!] as [number, number]),
  ];
  if (allPoints.length === 0) {
    return null; // Parent already shows a "no data" placeholder.
  }
  const lats = allPoints.map((p) => p[0]);
  const lngs = allPoints.map((p) => p[1]);
  const minLat = Math.min(...lats);
  const maxLat = Math.max(...lats);
  const minLng = Math.min(...lngs);
  const maxLng = Math.max(...lngs);
  const center: [number, number] = [
    (minLat + maxLat) / 2,
    (minLng + maxLng) / 2,
  ];

  const start = route[0];
  const end = route[route.length - 1];

  return (
    <MapContainer
      center={center}
      zoom={13}
      style={{ height: "100%", width: "100%" }}
      scrollWheelZoom
    >
      <TileLayer url="https://{s}.tile.openstreetmap.org/{z}/{x}/{y}.png" />
      <FitToBounds
        bounds={[
          [minLat, minLng],
          [maxLat, maxLng],
        ]}
      />

      {/* Route polyline — drawn in two layers:
            1. base saffron, the whole route
            2. event-affected segments overlaid on top in
               severity-coloured slices, with overlapping event
               windows merged into single segments so a stretch
               of repeated bad driving reads as one solid red
               band rather than a strobe of N short flashes. */}
      {route.length >= 2 && (
        <>
          <Polyline
            positions={route.map((p) => [p.lat, p.lng] as [number, number])}
            pathOptions={{ color: "#FF9500", weight: 4, opacity: 0.75 }}
          />
          {buildEventSegments(route, events).map((seg, i) => (
            <Polyline
              key={i}
              positions={route
                .slice(seg.start, seg.end + 1)
                .map((p) => [p.lat, p.lng] as [number, number])}
              pathOptions={{ color: seg.color, weight: 6, opacity: 0.9 }}
            />
          ))}
        </>
      )}

      {/* Start / End markers */}
      {start && (
        <Marker position={[start.lat, start.lng]} icon={endpointPin("Start")}>
          <Popup>Start</Popup>
        </Marker>
      )}
      {end && (end.lat !== start?.lat || end.lng !== start?.lng) && (
        <Marker position={[end.lat, end.lng]} icon={endpointPin("End")}>
          <Popup>End</Popup>
        </Marker>
      )}

      {/* Event pins */}
      {pinnedEvents.map((e, i) => (
        <Marker
          key={i}
          position={[e.lat!, e.lng!]}
          icon={eventPin(e.type, e.kept)}
        >
          <Popup>
            <div className="text-xs">
              <div className="font-medium">
                {e.type} (tier {e.severity})
                {!e.kept && (
                  <span className="ml-1 text-gray-400">· filtered</span>
                )}
              </div>
              <div className="text-gray-500 mt-0.5">
                {new Date(e.at).toLocaleTimeString()}
                {e.speed_kmh !== null && ` · ${Math.round(e.speed_kmh)} km/h`}
              </div>
            </div>
          </Popup>
        </Marker>
      ))}
    </MapContainer>
  );
}

function FitToBounds({
  bounds,
}: {
  bounds: [[number, number], [number, number]];
}) {
  const map = useMap();
  useEffect(() => {
    map.fitBounds(bounds, { padding: [24, 24], maxZoom: 16 });
  }, [map, bounds]);
  return null;
}

// ── Polyline event-segment coloring ─────────────────────────────────────
//
// Each kept event with a lat/lng gets snapped to its nearest
// polyline point (squared-Euclidean distance — fine for the small
// city scale we're rendering, no need for the haversine machinery).
// A ±HALF_WINDOW point window around that index is the "affected"
// stretch. Windows whose [start, end] ranges touch or near-touch
// are merged into one bigger range — so a dozen brake events on a
// single bad stretch become one solid coloured band, not twelve
// stuttering flashes.
//
// When merging, the higher-severity / more-serious-type colour
// wins (CRASH > BRAKE/ACCEL tier 3 > tier 2 > tier 1 > TURN).

type Segment = { start: number; end: number; color: string; rank: number };

const HALF_WINDOW = 15;      // ±15 polyline points = ±15s at 1Hz
const MERGE_GAP = 8;         // segments within 8 points fuse together

function buildEventSegments(
  route: LatLng[],
  events: TripDetailEvent[],
): Segment[] {
  if (route.length < 2) return [];
  const raw: Segment[] = [];
  for (const e of events) {
    if (e.lat === null || e.lng === null) continue;
    if (!e.kept) continue;  // filtered events don't get coloured on the route
    const idx = nearestRouteIndex(route, e.lat, e.lng);
    if (idx === -1) continue;
    const start = Math.max(0, idx - HALF_WINDOW);
    const end = Math.min(route.length - 1, idx + HALF_WINDOW);
    raw.push({
      start,
      end,
      color: colorForEvent(e.type, e.severity),
      rank: rankForEvent(e.type, e.severity),
    });
  }
  if (raw.length === 0) return [];

  // Sort by start index then merge.
  raw.sort((a, b) => a.start - b.start);
  const merged: Segment[] = [raw[0]];
  for (let i = 1; i < raw.length; i++) {
    const cur = raw[i];
    const last = merged[merged.length - 1];
    if (cur.start <= last.end + MERGE_GAP) {
      // Overlap or near-overlap → fuse.
      last.end = Math.max(last.end, cur.end);
      if (cur.rank > last.rank) {
        last.color = cur.color;
        last.rank = cur.rank;
      }
    } else {
      merged.push({ ...cur });
    }
  }
  return merged;
}

function nearestRouteIndex(route: LatLng[], lat: number, lng: number): number {
  let best = -1;
  let bestSqD = Infinity;
  for (let i = 0; i < route.length; i++) {
    const dLat = route[i].lat - lat;
    const dLng = route[i].lng - lng;
    const sq = dLat * dLat + dLng * dLng;
    if (sq < bestSqD) {
      bestSqD = sq;
      best = i;
    }
  }
  return best;
}

function colorForEvent(type: string, severity: number): string {
  if (type === "CRASH") return "#7C0A02";
  if (type === "TURN") return "#FF9F0A";
  // BRAKE / ACCEL — colour intensity tracks severity tier.
  if (severity >= 3) return "#FF3B30";
  if (severity >= 2) return "#FF453A";
  return "#FF9F0A";
}

function rankForEvent(type: string, severity: number): number {
  if (type === "CRASH") return 100;
  if (type === "TURN") return 10 + severity;
  return 50 + severity * 5; // BRAKE/ACCEL tier 1 = 55, tier 3 = 65
}
