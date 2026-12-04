// Loader for reference trip fixtures under test/fixtures/*.json. Keeps
// JSON parsing out of the individual tests so they stay focused on
// scoring assertions.
//
// The [expectedFixtureVersion] guard makes stale-format fixtures fail
// loudly instead of silently mis-parsing when the schema evolves.

import 'dart:convert';
import 'dart:io';

import 'package:drivein/scoring/scoring_pipeline.dart';
import 'package:drivein/services/weather/weather_provider.dart';

const int expectedFixtureVersion = 1;

class LoadedFixture {
  final TripInput input;
  final Map<(double, double), int?> mockSpeedLimits;
  final WeatherCondition mockWeather;
  final int expectedScore;
  final int expectedBrakingCount;
  final int expectedAccelerationCount;
  final int expectedTurnCount;
  final int expectedSpeedingSeconds;

  const LoadedFixture({
    required this.input,
    required this.mockSpeedLimits,
    required this.mockWeather,
    required this.expectedScore,
    required this.expectedBrakingCount,
    required this.expectedAccelerationCount,
    required this.expectedTurnCount,
    required this.expectedSpeedingSeconds,
  });
}

LoadedFixture loadTripFixture(String filename) {
  final path = 'test/fixtures/$filename';
  final raw = File(path).readAsStringSync();
  final json = jsonDecode(raw) as Map<String, dynamic>;

  final version = json['fixtureVersion'];
  if (version != expectedFixtureVersion) {
    throw StateError(
      'Fixture $filename has fixtureVersion=$version but loader '
      'expects $expectedFixtureVersion. Regenerate the fixture or '
      'bump the loader.',
    );
  }

  final accel = (json['accelerometerSamples'] as List)
      .map((e) => AccelerometerSample.fromJson(e as Map<String, dynamic>))
      .toList();
  final gps = (json['gpsSamples'] as List)
      .map((e) => GpsSample.fromJson(e as Map<String, dynamic>))
      .toList();

  final input = TripInput(
    accelerometerSamples: accel,
    gpsSamples: gps,
    tripStartTime: DateTime.parse(json['tripStartTime'] as String),
  );

  final rawLimits =
      (json['mockSpeedLimits'] as Map?)?.cast<String, dynamic>() ?? const {};
  final speedLimits = <(double, double), int?>{
    for (final e in rawLimits.entries)
      _parseLatLngKey(e.key): e.value as int?,
  };

  final counts = (json['expectedEventCounts'] as Map).cast<String, dynamic>();

  return LoadedFixture(
    input: input,
    mockSpeedLimits: speedLimits,
    mockWeather: _parseWeather(json['mockWeather'] as String),
    expectedScore: json['expectedScore'] as int,
    expectedBrakingCount: counts['braking'] as int,
    expectedAccelerationCount: counts['acceleration'] as int,
    expectedTurnCount: counts['turn'] as int,
    expectedSpeedingSeconds: json['expectedSpeedingSeconds'] as int? ?? 0,
  );
}

(double, double) _parseLatLngKey(String key) {
  final parts = key.split(',');
  return (double.parse(parts[0]), double.parse(parts[1]));
}

WeatherCondition _parseWeather(String name) {
  return WeatherCondition.values.firstWhere(
    (w) => w.name == name,
    orElse: () => WeatherCondition.clear,
  );
}
