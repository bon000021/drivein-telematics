import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:drivein/services/weather/weather_provider.dart';

void main() {
  group('OpenMeteoWeatherProvider.mapWmoCode', () {
    test('clear / partly cloudy / overcast → clear', () {
      expect(OpenMeteoWeatherProvider.mapWmoCode(0), WeatherCondition.clear);
      expect(OpenMeteoWeatherProvider.mapWmoCode(1), WeatherCondition.clear);
      expect(OpenMeteoWeatherProvider.mapWmoCode(2), WeatherCondition.clear);
      expect(OpenMeteoWeatherProvider.mapWmoCode(3), WeatherCondition.clear);
    });

    test('45/48 → fog', () {
      expect(OpenMeteoWeatherProvider.mapWmoCode(45), WeatherCondition.fog);
      expect(OpenMeteoWeatherProvider.mapWmoCode(48), WeatherCondition.fog);
    });

    test('drizzle, rain, rain showers → rain', () {
      expect(OpenMeteoWeatherProvider.mapWmoCode(51), WeatherCondition.rain);
      expect(OpenMeteoWeatherProvider.mapWmoCode(63), WeatherCondition.rain);
      expect(OpenMeteoWeatherProvider.mapWmoCode(67), WeatherCondition.rain);
      expect(OpenMeteoWeatherProvider.mapWmoCode(82), WeatherCondition.rain);
    });

    test('snow codes → snow', () {
      expect(OpenMeteoWeatherProvider.mapWmoCode(71), WeatherCondition.snow);
      expect(OpenMeteoWeatherProvider.mapWmoCode(77), WeatherCondition.snow);
      expect(OpenMeteoWeatherProvider.mapWmoCode(85), WeatherCondition.snow);
      expect(OpenMeteoWeatherProvider.mapWmoCode(86), WeatherCondition.snow);
    });

    test('thunderstorm codes', () {
      expect(OpenMeteoWeatherProvider.mapWmoCode(95),
          WeatherCondition.thunderstorm);
      expect(OpenMeteoWeatherProvider.mapWmoCode(99),
          WeatherCondition.thunderstorm);
    });

    test('unknown codes default to clear', () {
      expect(OpenMeteoWeatherProvider.mapWmoCode(-1), WeatherCondition.clear);
      expect(OpenMeteoWeatherProvider.mapWmoCode(999), WeatherCondition.clear);
    });
  });

  group('OpenMeteoWeatherProvider.getAt', () {
    test('parses current.weather_code from success response', () async {
      final client = MockClient((req) async => http.Response(
            jsonEncode({
              'current': {'weather_code': 63}
            }),
            200,
          ));
      final p = OpenMeteoWeatherProvider(client: client);
      expect(await p.getAt(12.9, 77.6), WeatherCondition.rain);
    });

    test('timeout returns clear (never throws)', () async {
      final client = MockClient((req) async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        return http.Response('{}', 200);
      });
      final p = OpenMeteoWeatherProvider(
        client: client,
        timeout: const Duration(milliseconds: 10),
      );
      expect(await p.getAt(12.9, 77.6), WeatherCondition.clear);
    });

    test('HTTP error returns clear', () async {
      final client = MockClient((req) async => http.Response('', 500));
      final p = OpenMeteoWeatherProvider(client: client);
      expect(await p.getAt(12.9, 77.6), WeatherCondition.clear);
    });

    test('missing weather_code returns clear', () async {
      final client = MockClient(
          (req) async => http.Response(jsonEncode({'current': {}}), 200));
      final p = OpenMeteoWeatherProvider(client: client);
      expect(await p.getAt(12.9, 77.6), WeatherCondition.clear);
    });

    test('malformed JSON returns clear', () async {
      final client = MockClient((req) async => http.Response('not json', 200));
      final p = OpenMeteoWeatherProvider(client: client);
      expect(await p.getAt(12.9, 77.6), WeatherCondition.clear);
    });
  });
}
