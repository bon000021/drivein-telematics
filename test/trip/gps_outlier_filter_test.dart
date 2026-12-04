// GPS spike filter — the prev/next teleport rejection.

import 'package:flutter_test/flutter_test.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';

import 'package:drivein/core/models.dart';
import 'package:drivein/trip/gps_outlier_filter.dart';

RoutePoint _p(double lat, double lng) =>
    RoutePoint(LatLng(lat, lng), RouteQuality.good);

void main() {
  group('filterGpsSpikes', () {
    test('drops a single teleport spike between two on-road points', () {
      // A straight run heading east ~ every 20 m, with one fix flung
      // ~300 m north (a classic blip) in the middle.
      final route = [
        _p(17.3850, 78.4860),
        _p(17.3850, 78.4862),
        _p(17.3877, 78.4864), // ← spike: ~300 m north of the line
        _p(17.3850, 78.4866),
        _p(17.3850, 78.4868),
      ];
      final out = filterGpsSpikes(route);
      expect(out.length, 4);
      // The spike coordinate is gone.
      expect(out.any((r) => r.position.latitude > 17.386), isFalse);
      // Endpoints preserved.
      expect(out.first.position, route.first.position);
      expect(out.last.position, route.last.position);
    });

    test('keeps a legitimate sharp turn (no excursion-and-back)', () {
      // 90° corner: east then north. cur is a real vertex, not a spike.
      final route = [
        _p(17.3850, 78.4860),
        _p(17.3850, 78.4864), // corner
        _p(17.3854, 78.4864),
        _p(17.3858, 78.4864),
      ];
      expect(filterGpsSpikes(route).length, route.length);
    });

    test('handles consecutive spikes in one call', () {
      final route = [
        _p(17.3850, 78.4860),
        _p(17.3880, 78.4862), // spike 1 (north)
        _p(17.3820, 78.4864), // spike 2 (south)
        _p(17.3850, 78.4866),
        _p(17.3850, 78.4868),
      ];
      final out = filterGpsSpikes(route);
      expect(out.length, 3);
      expect(
        out.every((r) => (r.position.latitude - 17.3850).abs() < 0.001),
        isTrue,
      );
    });

    test('short routes (<3 pts) pass through untouched', () {
      final route = [_p(1, 1), _p(2, 2)];
      expect(filterGpsSpikes(route), route);
    });

    test('routeDistanceKm ignores the excised spike', () {
      // Without filtering, the spike adds a large out-and-back leg.
      final route = [
        _p(17.3850, 78.4860),
        _p(17.3877, 78.4862), // spike
        _p(17.3850, 78.4864),
      ];
      final raw = routeDistanceKm(route);
      final clean = routeDistanceKm(filterGpsSpikes(route));
      expect(clean, lessThan(raw));
    });

    test('gpsMetres is sane (~111 m per 0.001° latitude)', () {
      final d = gpsMetres(const LatLng(17.3850, 78.4860),
          const LatLng(17.3860, 78.4860));
      expect(d, closeTo(111.0, 5.0));
    });
  });
}
