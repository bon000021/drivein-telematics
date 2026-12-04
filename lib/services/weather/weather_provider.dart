// Weather context for trip scoring. Call [WeatherProvider.getAt] once at
// trip start with the GPS origin; cache the result for the trip's
// lifetime. Weather changes slowly relative to typical trip length, so
// mid-trip re-fetches are noise, not signal.
//
// ⚠️ Never let a weather lookup block trip start. The [OpenMeteoWeatherProvider]
//    has a short timeout and falls back to [WeatherCondition.clear] on any
//    failure — callers should still wrap the call in their own timeout
//    discipline if they can't tolerate a few seconds of latency.
// ⚠️ Open-Meteo's free tier is for non-commercial use. Before monetising
//    DriveIn (insurer pilots, paid app), switch to a commercial tier or
//    a paid alternative. See lib/config/api_config.dart.

import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:http/http.dart' as http;

import '../../config/api_config.dart';

/// Coarse weather categories. Five values by design — finer gradations
/// don't help scoring (drizzle vs. steady rain is not meaningfully
/// different at the wheel) and dilute the signal.
enum WeatherCondition { clear, rain, fog, snow, thunderstorm }

abstract class WeatherProvider {
  Future<WeatherCondition> getAt(double lat, double lng);
}

class OpenMeteoWeatherProvider implements WeatherProvider {
  final http.Client _client;
  final String endpoint;
  final Duration timeout;

  OpenMeteoWeatherProvider({
    http.Client? client,
    this.endpoint = ApiConfig.openMeteoEndpoint,
    this.timeout = ApiConfig.openMeteoTimeout,
  }) : _client = client ?? http.Client();

  @override
  Future<WeatherCondition> getAt(double lat, double lng) async {
    final uri = Uri.parse(endpoint).replace(queryParameters: {
      'latitude': lat.toString(),
      'longitude': lng.toString(),
      'current': 'weather_code',
    });

    http.Response res;
    try {
      res = await _client.get(uri).timeout(timeout);
    } on TimeoutException {
      developer.log('Open-Meteo timeout — defaulting to clear',
          name: 'OpenMeteoWeatherProvider');
      return WeatherCondition.clear;
    } catch (e) {
      developer.log('Open-Meteo error: $e — defaulting to clear',
          name: 'OpenMeteoWeatherProvider');
      return WeatherCondition.clear;
    }
    if (res.statusCode != 200) return WeatherCondition.clear;

    try {
      final body = jsonDecode(res.body) as Map<String, dynamic>;
      final current = body['current'] as Map<String, dynamic>?;
      final code = current?['weather_code'] as num?;
      if (code == null) return WeatherCondition.clear;
      return mapWmoCode(code.toInt());
    } catch (_) {
      return WeatherCondition.clear;
    }
  }

  /// WMO weather interpretation codes → [WeatherCondition]. Unknown or
  /// benign codes (clear, partly cloudy, overcast) collapse to `clear`
  /// because none of them change driving risk materially.
  ///
  /// Visible for testing.
  static WeatherCondition mapWmoCode(int code) {
    if (code == 45 || code == 48) return WeatherCondition.fog;
    if (code >= 95 && code <= 99) return WeatherCondition.thunderstorm;
    if ((code >= 71 && code <= 77) || code == 85 || code == 86) {
      return WeatherCondition.snow;
    }
    if ((code >= 51 && code <= 67) || (code >= 80 && code <= 82)) {
      return WeatherCondition.rain;
    }
    return WeatherCondition.clear;
  }

  void close() => _client.close();
}
