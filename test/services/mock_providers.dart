// Mock implementations of the service providers for testing scoring
// logic (and the provider decorators themselves) without any network
// calls. Never let real tests hit Overpass or Open-Meteo — those are
// shared community resources and CI abuse will get us blocked.

import 'package:drivein/services/speed_limit/speed_limit_provider.dart';
import 'package:drivein/services/weather/weather_provider.dart';

/// Returns pre-programmed speed limits keyed by a (lat, lng) pair, or a
/// single default for any point. Records every call for assertions.
class MockSpeedLimitProvider implements SpeedLimitProvider {
  final Map<String, int?> byPoint;
  final int? defaultLimit;
  final List<(double, double)> calls = [];

  MockSpeedLimitProvider({
    Map<(double, double), int?>? byPoint,
    this.defaultLimit,
  }) : byPoint = {
          for (final e in (byPoint ?? const {}).entries)
            '${e.key.$1},${e.key.$2}': e.value,
        };

  @override
  Future<int?> getSpeedLimitKmh(double lat, double lng) async {
    calls.add((lat, lng));
    final key = '$lat,$lng';
    if (byPoint.containsKey(key)) return byPoint[key];
    return defaultLimit;
  }
}

class MockWeatherProvider implements WeatherProvider {
  WeatherCondition nextResponse;
  final List<(double, double)> calls = [];

  MockWeatherProvider({this.nextResponse = WeatherCondition.clear});

  @override
  Future<WeatherCondition> getAt(double lat, double lng) async {
    calls.add((lat, lng));
    return nextResponse;
  }
}
