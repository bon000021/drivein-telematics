// Pure vehicle-binding logic: given the DriveIn beacons currently in
// sight, decide which vehicle this phone is in. No BLE dependencies —
// unit-tested in test/beacon/vehicle_binder_test.dart.
//
// Heuristic (Phase 1, documented in the beacon spec): strongest RSSI
// wins. The nearest beacon is almost always the vehicle you're
// sitting in; through-dashboard attenuation between two adjacent cars
// is typically >10 dB, comfortably above per-advert jitter once
// smoothed. The beacon debug screen exists precisely to gather
// real-world RSSI-gap data before Phase 2 trusts this harder.

class BeaconSighting {
  final int fleetId; // iBeacon Major
  final int vehicleId; // iBeacon Minor
  /// Exponentially smoothed RSSI (dBm). Smoothing happens at the
  /// scanner layer; the binder just compares.
  final double rssi;
  final DateTime lastSeen;
  const BeaconSighting({
    required this.fleetId,
    required this.vehicleId,
    required this.rssi,
    required this.lastSeen,
  });
}

class VehicleBinding {
  final int fleetId;
  final int vehicleId;
  final double rssi;
  const VehicleBinding({
    required this.fleetId,
    required this.vehicleId,
    required this.rssi,
  });
}

/// How stale a sighting may be and still count. Beacons advertise at
/// ~400 ms; missing for 10 s means gone (driver walked away, board
/// unplugged) — sub-second dropouts at red lights survive easily.
const Duration kSightingMaxAge = Duration(seconds: 10);

/// Pick the vehicle to bind: strongest smoothed RSSI among fresh
/// sightings. Returns null when nothing fresh is visible — the caller
/// then behaves exactly as today (beacon is additive, never blocking).
VehicleBinding? pickVehicle(
  List<BeaconSighting> sightings, {
  required DateTime now,
}) {
  BeaconSighting? best;
  for (final s in sightings) {
    if (now.difference(s.lastSeen) > kSightingMaxAge) continue;
    if (best == null || s.rssi > best.rssi) best = s;
  }
  if (best == null) return null;
  return VehicleBinding(
    fleetId: best.fleetId,
    vehicleId: best.vehicleId,
    rssi: best.rssi,
  );
}
