#!/usr/bin/env python3
"""Drill into specific trip CSV gaps to classify them:
- Sensor-and-GPS pause (Doze full suspension)
- GPS-only pause (sensors kept running)
- Car stationary (legitimate, no Doze)
"""
import csv
import math
import os
import sys

TRIPS_DIR = "./trips"  # put exported trip CSVs here


def haversine_m(lat1, lon1, lat2, lon2):
    R = 6371000.0
    p1 = math.radians(lat1)
    p2 = math.radians(lat2)
    dp = math.radians(lat2 - lat1)
    dl = math.radians(lon2 - lon1)
    a = math.sin(dp / 2) ** 2 + math.cos(p1) * math.cos(p2) * math.sin(dl / 2) ** 2
    return 2 * R * math.atan2(math.sqrt(a), math.sqrt(1 - a))


def load_rows(path):
    with open(path, "r", encoding="utf-8") as f:
        for line in f:
            if not line.startswith("#"):
                header_line = line
                break
        reader = csv.DictReader(f, fieldnames=header_line.strip().split(","))
        return list(reader)


def analyze_file(path, gap_threshold_s=5):
    name = os.path.basename(path)
    rows = load_rows(path)
    n = len(rows)
    print(f"\n=== {name}  ({n} rows) ===")
    gaps = []
    for i in range(1, n):
        try:
            t0 = int(rows[i-1]["timestamp_ms"])
            t1 = int(rows[i]["timestamp_ms"])
        except Exception:
            continue
        dt = (t1 - t0) / 1000.0
        if dt < gap_threshold_s:
            continue
        # Speed just before + after the gap
        try:
            s0 = float(rows[i-1]["speed_kmh"]) if rows[i-1]["speed_kmh"] else 0
            s1 = float(rows[i]["speed_kmh"]) if rows[i]["speed_kmh"] else 0
        except Exception:
            s0 = s1 = 0
        # Distance moved across the gap
        try:
            lat0 = float(rows[i-1]["lat"]) if rows[i-1].get("lat") else None
            lng0 = float(rows[i-1]["lng"]) if rows[i-1].get("lng") else None
            lat1 = float(rows[i]["lat"]) if rows[i].get("lat") else None
            lng1 = float(rows[i]["lng"]) if rows[i].get("lng") else None
            dist_m = haversine_m(lat0, lng0, lat1, lng1) if all(x is not None for x in (lat0, lng0, lat1, lng1)) else None
        except Exception:
            dist_m = None
        gaps.append({
            "i": i,
            "dt_s": dt,
            "t0_ms": t0,
            "t1_ms": t1,
            "speed_before": s0,
            "speed_after": s1,
            "dist_m_across": dist_m,
        })

    if not gaps:
        print("  no gaps > 5s")
        return

    for g in gaps[:30]:
        # Classify. Displacement outranks endpoint speeds: the
        # 2026-07-04 drive froze at a momentary stop and woke after
        # parking (speed 0 -> 0) yet covered 9.2 km in the gap — a
        # speeds-first rule labelled that "STATIONARY (legitimate)".
        # 200 m threshold clears parked-GPS jitter by an order of
        # magnitude; real freezes displace km.
        was_moving = g["speed_before"] > 5 or g["speed_after"] > 5
        moved_across = g["dist_m_across"] is not None and g["dist_m_across"] > 200
        category = ""
        if moved_across:
            category = "DOZE/SENSOR-PAUSE (distance accumulated -> data loss)"
        elif was_moving:
            category = "SENSOR-PAUSE but car stopped (red light?)"
        else:
            category = "STATIONARY (legitimate, parked or stopped)"
        print(f"  gap@{g['t0_ms']%1000000}ms: {g['dt_s']:.1f}s  "
              f"speed {g['speed_before']:.0f}-{g['speed_after']:.0f} km/h  "
              f"dist {('%.0f m' % g['dist_m_across']) if g['dist_m_across'] is not None else 'no-latlng':>10}  "
              f"-> {category}")
    if len(gaps) > 30:
        print(f"  ... +{len(gaps)-30} more gaps")


def main():
    # Focus on the most recent 4 trips with visible gaps
    targets = [
        "trip_2026-05-25T10-24-50.csv",
        "trip_2026-05-27T10-36-26.csv",
        "trip_2026-05-27T19-45-20.csv",
        "trip_2026-05-28T11-15-34.csv",
        "trip_2026-05-28T20-05-17.csv",
    ]
    for fn in targets:
        path = os.path.join(TRIPS_DIR, fn)
        if os.path.exists(path):
            analyze_file(path)
        else:
            print(f"NOT FOUND: {path}")


if __name__ == "__main__":
    main()
