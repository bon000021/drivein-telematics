import 'package:flutter_test/flutter_test.dart';

import 'package:drivein/beacon/vehicle_binder.dart';

void main() {
  final now = DateTime(2026, 7, 6, 12, 0, 0);

  BeaconSighting s(int vehicle, double rssi, {Duration age = Duration.zero}) =>
      BeaconSighting(
        fleetId: 1,
        vehicleId: vehicle,
        rssi: rssi,
        lastSeen: now.subtract(age),
      );

  group('pickVehicle', () {
    test('strongest RSSI wins', () {
      final b = pickVehicle([s(1, -70), s(2, -55)], now: now);
      expect(b!.vehicleId, 2);
      expect(b.rssi, -55);
    });

    test('single sighting binds', () {
      expect(pickVehicle([s(1, -80)], now: now)!.vehicleId, 1);
    });

    test('empty list → null (trip proceeds beaconless)', () {
      expect(pickVehicle(const [], now: now), isNull);
    });

    test('stale sightings are ignored', () {
      final b = pickVehicle(
        [
          s(1, -40, age: const Duration(seconds: 30)), // strong but stale
          s(2, -75),
        ],
        now: now,
      );
      expect(b!.vehicleId, 2);
    });

    test('all stale → null', () {
      expect(
        pickVehicle([s(1, -40, age: const Duration(seconds: 11))], now: now),
        isNull,
      );
    });

    test('exactly at max age still counts', () {
      expect(
        pickVehicle([s(1, -60, age: kSightingMaxAge)], now: now),
        isNotNull,
      );
    });
  });
}
