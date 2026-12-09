#!/usr/bin/env python3
"""Deep analysis of all DRIVESCORE trip CSVs to find improvement leverage.

Pure stdlib so it runs anywhere. Reads every trip_*.csv in the trips
folder and produces one summary row per trip plus aggregate insights.
"""
import csv
import math
import os
import sys
from collections import defaultdict
from datetime import datetime

TRIPS_DIR = "./trips"  # put exported trip CSVs here


def haversine_m(lat1, lon1, lat2, lon2):
    R = 6371000.0
    p1 = math.radians(lat1)
    p2 = math.radians(lat2)
    dp = math.radians(lat2 - lat1)
    dl = math.radians(lon2 - lon1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * R * math.atan2(math.sqrt(a), math.sqrt(1 - a))


def parse_score_header(path):
    with open(path, "r", encoding="utf-8") as f:
        first = f.readline().strip()
    legacy = adv = disp = None
    if first.startswith("#"):
        for tok in first[1:].split():
            if "=" in tok:
                k, v = tok.split("=", 1)
                if k == "legacy_score":
                    legacy = v
                elif k == "advanced_score":
                    adv = v
                elif k == "display_score":
                    disp = v
    return legacy, adv, disp


def analyze_trip(path):
    name = os.path.basename(path)
    legacy, adv, disp = parse_score_header(path)
    rows = []
    with open(path, "r", encoding="utf-8") as f:
        # Skip header comment line(s)
        for line in f:
            if not line.startswith("#"):
                header_line = line
                break
        reader = csv.DictReader(f, fieldnames=header_line.strip().split(","))
        for r in reader:
            rows.append(r)

    n = len(rows)
    if n == 0:
        return {"file": name, "rows": 0}

    # Parse timestamps + speed + lat/lng + osm
    ts = []
    sp = []
    lat = []
    lng = []
    osm = []
    eff = []
    hw = []
    events = []
    gyroZ = []
    accel_mag = []
    relX = []
    relY = []
    for r in rows:
        try:
            ts.append(int(r["timestamp_ms"]))
        except Exception:
            ts.append(None)
        try:
            sp.append(float(r["speed_kmh"]))
        except Exception:
            sp.append(None)
        try:
            lat.append(float(r["lat"]) if r.get("lat") else None)
            lng.append(float(r["lng"]) if r.get("lng") else None)
        except Exception:
            lat.append(None)
            lng.append(None)
        try:
            osm.append(float(r["osm_limit_kmh"]) if r.get("osm_limit_kmh") else None)
        except Exception:
            osm.append(None)
        try:
            eff.append(float(r["eff_limit_kmh"]) if r.get("eff_limit_kmh") else None)
        except Exception:
            eff.append(None)
        try:
            hw.append(int(r["is_highway"]) if r.get("is_highway") else 0)
        except Exception:
            hw.append(0)
        events.append((r.get("event") or "").strip())
        try:
            gyroZ.append(float(r["gyroZ"]))
        except Exception:
            gyroZ.append(0.0)
        try:
            ax = float(r["accelX"]); ay = float(r["accelY"]); az = float(r["accelZ"])
            accel_mag.append(math.sqrt(ax*ax + ay*ay + az*az))
        except Exception:
            accel_mag.append(None)
        try:
            relX.append(float(r["relX"]))
            relY.append(float(r["relY"]))
        except Exception:
            relX.append(0.0)
            relY.append(0.0)

    duration_s = (ts[-1] - ts[0]) / 1000.0 if ts[0] and ts[-1] else 0.0

    # Distance from lat/lng (only where available)
    dist_m = 0.0
    for i in range(1, n):
        if lat[i] and lng[i] and lat[i-1] and lng[i-1]:
            d = haversine_m(lat[i-1], lng[i-1], lat[i], lng[i])
            if d < 500:  # reject GPS jumps
                dist_m += d
    dist_km = dist_m / 1000.0

    # Sampling gap analysis — detect Doze pauses
    gaps = []
    for i in range(1, n):
        if ts[i] and ts[i-1]:
            dt = ts[i] - ts[i-1]
            if dt > 500:  # >0.5 s between samples = something paused
                gaps.append(dt)
    total_gap_s = sum(gaps) / 1000.0
    max_gap_s = max(gaps) / 1000.0 if gaps else 0.0
    big_gaps = [g/1000 for g in gaps if g > 5000]

    # Speed stats
    valid_sp = [s for s in sp if s is not None]
    max_speed = max(valid_sp) if valid_sp else 0
    mean_speed = sum(valid_sp) / len(valid_sp) if valid_sp else 0
    moving_pct = sum(1 for s in valid_sp if s > 5) / len(valid_sp) * 100 if valid_sp else 0

    # OSM coverage (only meaningful where lat/lng exists)
    has_latlng = [i for i in range(n) if lat[i] and lng[i]]
    if has_latlng:
        osm_hits = sum(1 for i in has_latlng if osm[i] is not None)
        osm_pct = osm_hits / len(has_latlng) * 100
    else:
        osm_pct = None

    # Highway %
    hw_pct = sum(hw) / n * 100 if n else 0

    # Speeding seconds (where eff_limit known)
    speeding_samples = 0
    sample_dt = duration_s / n if n else 0.05
    for i in range(n):
        if sp[i] and eff[i] and sp[i] > eff[i]:
            speeding_samples += 1
    speeding_s = speeding_samples * sample_dt

    # Event analysis
    raw_events = [e for e in events if e]
    event_counts = defaultdict(int)
    low_conf = 0
    for e in raw_events:
        # Strip trailing ? for low-conf marker
        base = e.rstrip("?")
        if e.endswith("?"):
            low_conf += 1
        # Capture base type and tier
        for kind in ("BRAKE", "ACCEL", "TURN", "CRASH"):
            if base.startswith(kind):
                event_counts[base] += 1
                break

    # Detect bursts (multiple events in short window — possible cluster)
    burst_count = 0
    event_indices = [i for i, e in enumerate(events) if e]
    for i in range(len(event_indices) - 2):
        if ts[event_indices[i+2]] - ts[event_indices[i]] < 10000:
            burst_count += 1

    # Mid-trip orientation chaos: count low-conf events
    return {
        "file": name,
        "rows": n,
        "duration_min": round(duration_s / 60, 1),
        "distance_km": round(dist_km, 2),
        "max_speed_kmh": round(max_speed, 1),
        "mean_speed_moving_kmh": round(sum(s for s in valid_sp if s > 5) / max(1, sum(1 for s in valid_sp if s > 5)), 1) if valid_sp else 0,
        "moving_pct": round(moving_pct, 1),
        "legacy_score": legacy,
        "display_score": disp,
        "osm_coverage_pct": round(osm_pct, 1) if osm_pct is not None else "no-latlng",
        "highway_pct": round(hw_pct, 1),
        "speeding_seconds": round(speeding_s, 0),
        "total_events": len(raw_events),
        "low_conf_events": low_conf,
        "event_breakdown": dict(event_counts),
        "burst_count": burst_count,
        "n_samples": n,
        "sample_gaps_count": len(gaps),
        "total_gap_seconds": round(total_gap_s, 1),
        "max_gap_seconds": round(max_gap_s, 1),
        "big_gaps_over_5s": [round(g, 1) for g in big_gaps],
    }


def main():
    files = sorted(f for f in os.listdir(TRIPS_DIR) if f.startswith("trip_") and f.endswith(".csv"))
    print(f"Found {len(files)} trips\n")
    results = []
    for fn in files:
        path = os.path.join(TRIPS_DIR, fn)
        try:
            r = analyze_trip(path)
            results.append(r)
        except Exception as e:
            print(f"ERROR {fn}: {e}", file=sys.stderr)

    # Print compact summary table
    print(f"{'Trip':<32} {'Dur':>5} {'Dist':>6} {'Spd':>5} {'Score':>5} {'OSM':>6} {'HW':>5} {'Spd-s':>6} {'Ev':>3} {'LC':>3} {'Bursts':>7} {'BigGap':>30}")
    print("-" * 150)
    for r in results:
        if r.get("rows", 0) == 0:
            continue
        gaps_str = ", ".join(str(g) for g in r["big_gaps_over_5s"][:5])
        if len(r["big_gaps_over_5s"]) > 5:
            gaps_str += f" +{len(r['big_gaps_over_5s'])-5}"
        print(f"{r['file'][:32]:<32} {r['duration_min']:>5} {r['distance_km']:>6} "
              f"{r['max_speed_kmh']:>5} {r['display_score'] or '-':>5} "
              f"{str(r['osm_coverage_pct']):>6} {r['highway_pct']:>5} "
              f"{int(r['speeding_seconds']):>6} {r['total_events']:>3} "
              f"{r['low_conf_events']:>3} {r['burst_count']:>7}  {gaps_str:<30}")

    print()
    print("=" * 80)
    print("EVENT BREAKDOWNS PER TRIP")
    print("=" * 80)
    for r in results:
        if not r.get("event_breakdown"):
            continue
        print(f"{r['file']}: {r['event_breakdown']}")

    print()
    print("=" * 80)
    print("AGGREGATE TRENDS")
    print("=" * 80)
    # Sort by date
    by_date = sorted(results, key=lambda r: r["file"])
    # Cohort cutoffs. Set each to the export date on which a scoring
    # change landed, so the before/after comparison below is
    # meaningful for your own dataset.
    cohort_a = "trip_2025-03-17"  # e.g. the day the cluster filter shipped
    cohort_b = "trip_2025-03-20"  # e.g. the day the wake lock shipped

    pre_a = [r for r in by_date if r["file"] < cohort_a]
    post_a = [r for r in by_date if r["file"] >= cohort_a]
    post_b = [r for r in by_date if r["file"] >= cohort_b]
    last_3 = by_date[-3:]

    def mean(xs):
        xs = [x for x in xs if x is not None]
        return sum(xs) / len(xs) if xs else 0

    def cohort(name, group):
        if not group:
            print(f"{name}: empty")
            return
        scores = [int(r["display_score"]) for r in group if r["display_score"] and r["display_score"].isdigit()]
        osms = [r["osm_coverage_pct"] for r in group if isinstance(r["osm_coverage_pct"], (int, float))]
        gaps = [r["max_gap_seconds"] for r in group]
        total_gaps = [r["total_gap_seconds"] for r in group]
        evs = [r["total_events"] for r in group]
        lc = [r["low_conf_events"] for r in group]
        bursts = [r["burst_count"] for r in group]
        print(f"\n{name} (n={len(group)}):")
        print(f"  mean score:        {mean(scores):.1f}  ({min(scores) if scores else '-'}..{max(scores) if scores else '-'})")
        print(f"  mean OSM coverage: {mean(osms):.1f}%")
        print(f"  mean max-gap:      {mean(gaps):.1f}s")
        print(f"  mean total-gap:    {mean(total_gaps):.1f}s")
        print(f"  mean events/trip:  {mean(evs):.1f}")
        print(f"  mean low-conf/trip:{mean(lc):.1f}")
        print(f"  mean bursts:       {mean(bursts):.1f}")

    cohort(f"Before {cohort_a[5:]} (legacy / pre-cluster-filter)", pre_a)
    cohort(f"From {cohort_a[5:]} onwards (cluster filter live)", post_a)
    cohort(f"From {cohort_b[5:]} onwards (wake-lock + layered re-eval)", post_b)
    cohort("Last 3 trips", last_3)


if __name__ == "__main__":
    main()
