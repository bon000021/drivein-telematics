// Tests for the fleet upload pipeline (Part 1).
//
// Scope per the spec:
//   - payload serializer produces correct JSON shape
//   - backoff logic skips rows correctly
//
// No DB or network. The serializer is pure, and the backoff policy is
// exposed as a pure static method on UploadWorker so it can be pinned
// without spinning up sqflite or a fake HTTP server.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';

import 'package:drivein/core/models.dart';
import 'package:drivein/services/upload/polyline_encoder.dart';
import 'package:drivein/services/upload/trip_payload.dart';
import 'package:drivein/services/upload/upload_worker.dart';
import 'package:drivein/services/weather/weather_provider.dart';
import 'package:drivein/trip/trip_engine.dart';

/// Test helper for the otherwise-noisy SensorRow positional constructor.
SensorRow _row({
  required int tsMs,
  required double speedKmh,
  String event = '',
  double? lat,
  double? lng,
}) =>
    SensorRow(
      tsMs, 0, 0, 9.8, 0, speedKmh, 0, 0, event,
      lat: lat, lng: lng,
      effectiveLimitKmh: 80,
      isHighway: false,
    );

/// Like [_stubResult] but lets the caller inject a sensor log so we
/// can exercise the events + polyline extraction paths.
TripStopResult _stubResultWithLog({
  required List<SensorRow> log,
  required DateTime startedAt,
}) {
  return TripStopResult(
    score: 82,
    legacyScore: 82,
    advancedScore: null,
    seconds: 60,
    braking: 0,
    acceleration: 0,
    turns: 0,
    maxSpeedKmh: 78.4,
    speeding: 0,
    route: const <RoutePoint>[],
    sensorLog: log,
    distanceKm: 0.5,
    pattern: 'Normal',
    advice: '',
    tripDate: startedAt,
    smoothness: 100,
    speedSub: 100,
    contextSub: 100,
    contextLabel: 'Normal',
    speedingSeconds: 0,
    crashCount: 0,
    weather: WeatherCondition.clear,
    feedback: '',
    eventsRaw: 0,
    eventsClusterFiltered: 0,
    eventsPhantomFiltered: 0,
    eventsRescued: 0,
    eventsFinal: 0,
  );
}

TripStopResult _stubResult({
  int score = 82,
  int seconds = 600,
  double distanceKm = 12.3,
  DateTime? startedAt,
  int braking = 1,
  int accel = 2,
  int turns = 3,
  int speedingSeconds = 45,
  int crashCount = 0,
}) {
  return TripStopResult(
    score: score,
    legacyScore: score,
    advancedScore: null,
    seconds: seconds,
    braking: braking,
    acceleration: accel,
    turns: turns,
    maxSpeedKmh: 78.4,
    speeding: speedingSeconds,
    route: const <RoutePoint>[],
    sensorLog: const <SensorRow>[],
    distanceKm: distanceKm,
    pattern: 'Normal',
    advice: '',
    tripDate: startedAt ?? DateTime.utc(2026, 5, 24, 10, 30, 0),
    smoothness: 95,
    speedSub: 80,
    contextSub: 100,
    contextLabel: 'Normal',
    speedingSeconds: speedingSeconds,
    crashCount: crashCount,
    weather: WeatherCondition.clear,
    feedback: 'Clean trip.',
    eventsRaw: 0,
    eventsClusterFiltered: 0,
    eventsPhantomFiltered: 0,
    eventsRescued: 0,
    eventsFinal: 0,
  );
}

void main() {
  group('buildTripPayload', () {
    test('produces the documented JSON shape', () {
      final result = _stubResult();
      final payload = buildTripPayload(
        result: result,
        tripId: 'trip-uuid',
        driverId: 'driver-uuid',
        fleetId: 'fleet-uuid',
        vehicleClass: 'car',
        appVersion: '1.0.0+1',
      );

      // Top-level keys match the Part 2.5 schema exactly.
      expect(
        payload.keys.toSet(),
        {
          'trip_id',
          'driver_id',
          'fleet_id',
          'vehicle_class',
          'started_at',
          'ended_at',
          'score',
          'distance_km',
          'duration_seconds',
          'max_speed_kmh',
          'subscores',
          'counts',
          'events',
          'route_polyline',
          'app_version',
        },
      );

      expect(payload['trip_id'], 'trip-uuid');
      expect(payload['driver_id'], 'driver-uuid');
      expect(payload['fleet_id'], 'fleet-uuid');
      expect(payload['vehicle_class'], 'car');
      expect(payload['score'], 82);
      expect(payload['distance_km'], 12.3);
      expect(payload['duration_seconds'], 600);
      expect(payload['max_speed_kmh'], 78.4);
      expect(payload['app_version'], '1.0.0+1');
      // Empty sensor log → empty events list, empty polyline.
      expect(payload['events'], isEmpty);
      expect(payload['route_polyline'], '');
    });

    test('subscores and counts are nested int maps with fixed keys', () {
      final result = _stubResult(
        braking: 4, accel: 2, turns: 1, speedingSeconds: 90, crashCount: 0);
      final payload = buildTripPayload(
        result: result,
        tripId: 't', driverId: 'd', fleetId: 'f',
        vehicleClass: 'bus', appVersion: '1+1');

      final sub = payload['subscores'] as Map<String, dynamic>;
      expect(sub.keys.toSet(),
          {'smoothness', 'speed', 'context', 'consistency'});
      expect(sub['smoothness'], isA<int>());
      expect(sub['speed'], isA<int>());
      expect(sub['context'], isA<int>());
      expect(sub['consistency'], isA<int>());

      final counts = payload['counts'] as Map<String, dynamic>;
      expect(counts.keys.toSet(),
          {'brake', 'accel', 'turn', 'crash', 'speeding_seconds'});
      expect(counts['brake'], 4);
      expect(counts['accel'], 2);
      expect(counts['turn'], 1);
      expect(counts['crash'], 0);
      expect(counts['speeding_seconds'], 90);
    });

    test('started_at + duration drives ended_at as UTC ISO8601', () {
      final start = DateTime.utc(2026, 5, 24, 10, 30, 0);
      final result = _stubResult(seconds: 4337, startedAt: start);
      final payload = buildTripPayload(
        result: result,
        tripId: 't', driverId: 'd', fleetId: 'f',
        vehicleClass: 'car', appVersion: '1+1');

      expect(payload['started_at'], '2026-05-24T10:30:00.000Z');
      // 4337s after 10:30:00 → 11:42:17.
      expect(payload['ended_at'], '2026-05-24T11:42:17.000Z');
    });

    test('encodes cleanly as JSON and round-trips', () {
      final result = _stubResult();
      final payload = buildTripPayload(
        result: result,
        tripId: 't', driverId: 'd', fleetId: 'f',
        vehicleClass: 'auto_rickshaw', appVersion: '1+1');
      final encoded = encodeTripPayload(payload);
      final decoded = jsonDecode(encoded) as Map<String, dynamic>;
      expect(decoded['score'], 82);
      expect(decoded['vehicle_class'], 'auto_rickshaw');
      expect(decoded['subscores'], isA<Map<String, dynamic>>());
    });

    test('events list extracts non-empty event rows with severity tier', () {
      final start = DateTime.utc(2026, 5, 26, 12, 0, 0);
      final ts = start.millisecondsSinceEpoch;
      final log = <SensorRow>[
        // Non-event row — should be skipped by _extractEvents.
        _row(tsMs: ts, speedKmh: 30, lat: 17.35, lng: 78.37),
        // Tier-2 brake.
        _row(tsMs: ts + 1000, speedKmh: 45, event: 'BRAKE2',
            lat: 17.36, lng: 78.38),
        // Low-conf turn (trailing '?').
        _row(tsMs: ts + 2000, speedKmh: 50, event: 'TURN1?',
            lat: 17.37, lng: 78.39),
        // Composite — should split into two events.
        _row(tsMs: ts + 3000, speedKmh: 55, event: 'BRAKE1+TURN2',
            lat: 17.38, lng: 78.40),
      ];
      final result = _stubResultWithLog(log: log, startedAt: start);
      final payload = buildTripPayload(
        result: result,
        tripId: 't', driverId: 'd', fleetId: 'f',
        vehicleClass: 'car', appVersion: '1+1');

      final events = payload['events'] as List;
      // 1 brake + 1 turn (low-conf) + 1 brake + 1 turn = 4 events.
      expect(events, hasLength(4));

      // First event: tier-2 BRAKE, kept.
      final e0 = events[0] as Map<String, dynamic>;
      expect(e0['type'], 'BRAKE');
      expect(e0['severity'], 2);
      expect(e0['kept'], true);
      expect(e0['lat'], 17.36);
      expect(e0['speed_kmh'], 45);

      // Second event: low-conf TURN, severity 1, kept=false.
      final e1 = events[1] as Map<String, dynamic>;
      expect(e1['type'], 'TURN');
      expect(e1['severity'], 1);
      expect(e1['kept'], false);

      // Composite split — both inherit the same timestamp + location.
      final e2 = events[2] as Map<String, dynamic>;
      final e3 = events[3] as Map<String, dynamic>;
      expect(e2['type'], 'BRAKE');
      expect(e2['severity'], 1);
      expect(e3['type'], 'TURN');
      expect(e3['severity'], 2);
      expect(e2['at'], e3['at']);
      expect(e2['lat'], e3['lat']);
    });

    test('route_polyline downsamples to 1Hz then Google-encodes', () {
      final start = DateTime.utc(2026, 5, 26, 12, 0, 0);
      final ts = start.millisecondsSinceEpoch;
      // 4 samples across 2 seconds with the same second-bucket for
      // the first 3 — downsample should keep only seconds 0, 1.
      final log = <SensorRow>[
        _row(tsMs: ts + 100, speedKmh: 0, lat: 17.350, lng: 78.370),
        _row(tsMs: ts + 200, speedKmh: 0, lat: 17.351, lng: 78.371),
        _row(tsMs: ts + 300, speedKmh: 0, lat: 17.352, lng: 78.372),
        _row(tsMs: ts + 1500, speedKmh: 0, lat: 17.360, lng: 78.380),
      ];
      final result = _stubResultWithLog(log: log, startedAt: start);
      final payload = buildTripPayload(
        result: result,
        tripId: 't', driverId: 'd', fleetId: 'f',
        vehicleClass: 'car', appVersion: '1+1');

      final encoded = payload['route_polyline'] as String;
      expect(encoded, isNotEmpty);
      // Round-trip — should decode to the FIRST point of each second
      // (second 0: ts+100, second 1: ts+1500).
      final decoded = decodePolyline(encoded);
      expect(decoded, hasLength(2));
      expect(decoded[0].lat, closeTo(17.350, 1e-5));
      expect(decoded[0].lng, closeTo(78.370, 1e-5));
      expect(decoded[1].lat, closeTo(17.360, 1e-5));
      expect(decoded[1].lng, closeTo(78.380, 1e-5));
    });

    test('rows without GPS fix are skipped from the polyline', () {
      final start = DateTime.utc(2026, 5, 26, 12, 0, 0);
      final ts = start.millisecondsSinceEpoch;
      final log = <SensorRow>[
        // No fix yet → skipped.
        _row(tsMs: ts, speedKmh: 0),
        // First fix.
        _row(tsMs: ts + 2000, speedKmh: 5, lat: 17.350, lng: 78.370),
      ];
      final result = _stubResultWithLog(log: log, startedAt: start);
      final payload = buildTripPayload(
        result: result,
        tripId: 't', driverId: 'd', fleetId: 'f',
        vehicleClass: 'car', appVersion: '1+1');

      final decoded = decodePolyline(payload['route_polyline'] as String);
      expect(decoded, hasLength(1));
      expect(decoded[0].lat, closeTo(17.350, 1e-5));
    });
  });

  group('encodePolyline / decodePolyline round-trip', () {
    test('empty list returns empty string', () {
      expect(encodePolyline(const []), '');
    });

    test('single point round-trips', () {
      final encoded = encodePolyline(const [PolylinePoint(17.35, 78.37)]);
      final decoded = decodePolyline(encoded);
      expect(decoded, hasLength(1));
      expect(decoded[0].lat, closeTo(17.35, 1e-5));
      expect(decoded[0].lng, closeTo(78.37, 1e-5));
    });

    test('known Google example: (38.5,-120.2)→(40.7,-120.95)→(43.252,-126.453)', () {
      // From the official polyline algorithm doc.
      final encoded = encodePolyline(const [
        PolylinePoint(38.5, -120.2),
        PolylinePoint(40.7, -120.95),
        PolylinePoint(43.252, -126.453),
      ]);
      expect(encoded, r'_p~iF~ps|U_ulLnnqC_mqNvxq`@');
    });

    test('downsampleTo1Hz keeps the first sample of each second', () {
      final samples = <({int tsMs, double lat, double lng})>[
        (tsMs: 1000, lat: 1.0, lng: 1.0),
        (tsMs: 1500, lat: 1.1, lng: 1.1),
        (tsMs: 1999, lat: 1.2, lng: 1.2),
        (tsMs: 2000, lat: 2.0, lng: 2.0),
        (tsMs: 2999, lat: 2.9, lng: 2.9),
        (tsMs: 3000, lat: 3.0, lng: 3.0),
      ];
      final out = downsampleTo1Hz(samples);
      expect(out, hasLength(3));
      expect(out[0].lat, 1.0);
      expect(out[1].lat, 2.0);
      expect(out[2].lat, 3.0);
    });
  });

  group('UploadWorker.backoffWindowMinutes', () {
    test('grows as 2^attempts then clamps at 60', () {
      expect(UploadWorker.backoffWindowMinutes(0), 1);
      expect(UploadWorker.backoffWindowMinutes(1), 2);
      expect(UploadWorker.backoffWindowMinutes(2), 4);
      expect(UploadWorker.backoffWindowMinutes(3), 8);
      expect(UploadWorker.backoffWindowMinutes(4), 16);
      expect(UploadWorker.backoffWindowMinutes(5), 32);
      // 2^6 = 64 → clamped to 60.
      expect(UploadWorker.backoffWindowMinutes(6), 60);
      expect(UploadWorker.backoffWindowMinutes(10), 60);
      expect(UploadWorker.backoffWindowMinutes(19), 60);
    });

    test('never gives up — hourly retries continue past 20 attempts', () {
      // The pre-1.0.2 give-up threshold parked rows forever; the
      // July-2026 registration outage proved rows can become
      // uploadable again after arbitrarily many failures.
      expect(UploadWorker.backoffWindowMinutes(20), 60);
      expect(UploadWorker.backoffWindowMinutes(50), 60);
      expect(UploadWorker.backoffWindowMinutes(1000), 60);
    });
  });

  group('UploadWorker.normalizeSupabaseBase', () {
    test('passes through a clean base URL', () {
      expect(
        UploadWorker.normalizeSupabaseBase('https://abc.supabase.co'),
        'https://abc.supabase.co',
      );
    });

    test('strips a trailing slash', () {
      expect(
        UploadWorker.normalizeSupabaseBase('https://abc.supabase.co/'),
        'https://abc.supabase.co',
      );
    });

    test('strips a trailing /rest/v1 with or without slash', () {
      expect(
        UploadWorker.normalizeSupabaseBase('https://abc.supabase.co/rest/v1'),
        'https://abc.supabase.co',
      );
      expect(
        UploadWorker.normalizeSupabaseBase('https://abc.supabase.co/rest/v1/'),
        'https://abc.supabase.co',
      );
    });

    test('trims whitespace', () {
      expect(
        UploadWorker.normalizeSupabaseBase('  https://abc.supabase.co  '),
        'https://abc.supabase.co',
      );
    });
  });

  group('UploadWorker.shouldSkipForBackoff', () {
    final now = DateTime.utc(2026, 5, 24, 12, 0, 0);

    test('never skips a row with zero attempts', () {
      expect(
        UploadWorker.shouldSkipForBackoff(
          attempts: 0, lastAttemptAt: null, now: now),
        isFalse,
      );
      // Even with a stale lastAttemptAt, attempts == 0 means we haven't
      // really tried yet — don't skip.
      expect(
        UploadWorker.shouldSkipForBackoff(
          attempts: 0,
          lastAttemptAt: now.subtract(const Duration(hours: 1)),
          now: now),
        isFalse,
      );
    });

    test('skips when inside the window, allows once it has elapsed', () {
      // attempts=2 → 4 minute window.
      expect(
        UploadWorker.shouldSkipForBackoff(
          attempts: 2,
          lastAttemptAt: now.subtract(const Duration(minutes: 1)),
          now: now),
        isTrue,
      );
      expect(
        UploadWorker.shouldSkipForBackoff(
          attempts: 2,
          lastAttemptAt: now.subtract(const Duration(minutes: 5)),
          now: now),
        isFalse,
      );
    });

    test('respects the 60-minute clamp on high attempts', () {
      // attempts=10 → 60 minute window.
      expect(
        UploadWorker.shouldSkipForBackoff(
          attempts: 10,
          lastAttemptAt: now.subtract(const Duration(minutes: 45)),
          now: now),
        isTrue,
      );
      expect(
        UploadWorker.shouldSkipForBackoff(
          attempts: 10,
          lastAttemptAt: now.subtract(const Duration(minutes: 61)),
          now: now),
        isFalse,
      );
    });

    test('high-attempt rows stay retryable after the hourly window', () {
      // Was "always skips once the give-up threshold is reached" —
      // inverted in 1.0.2: a stale row past 20 attempts retries
      // hourly forever instead of being parked (see the July-2026
      // registration outage).
      expect(
        UploadWorker.shouldSkipForBackoff(
          attempts: 20,
          lastAttemptAt: now.subtract(const Duration(days: 30)),
          now: now),
        isFalse,
      );
      // Within the hourly window it still backs off.
      expect(
        UploadWorker.shouldSkipForBackoff(
          attempts: 20,
          lastAttemptAt: now.subtract(const Duration(minutes: 30)),
          now: now),
        isTrue,
      );
    });

    test('null lastAttemptAt with non-zero attempts (corrupt row) does not skip', () {
      // Defensive: if the DB row has attempts>0 but no timestamp, treat
      // it as ready so it gets a chance — better than stalling forever.
      expect(
        UploadWorker.shouldSkipForBackoff(
          attempts: 3, lastAttemptAt: null, now: now),
        isFalse,
      );
    });
  });

  group('UploadWorker.isAlreadyUploaded', () {
    test('409 with duplicate-key code 23505 is success', () {
      expect(UploadWorker.isAlreadyUploaded(409, '{"code":"23505"}'), isTrue);
    });

    test('409 with FK code 23503 is a REAL failure, never success', () {
      expect(UploadWorker.isAlreadyUploaded(409, '{"code":"23503"}'), isFalse);
    });

    test('non-409 statuses never match', () {
      expect(UploadWorker.isAlreadyUploaded(400, '{"code":"23505"}'), isFalse);
      expect(UploadWorker.isAlreadyUploaded(201, ''), isFalse);
    });
  });
}
