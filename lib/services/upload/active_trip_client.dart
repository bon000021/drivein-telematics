// Live trip heartbeat — keeps the dashboard's "active trips" banner
// fresh while a trip is recording.
//
// Fire-and-forget POST to the `active_trips` table via PostgREST every
// ~30 seconds during a trip (see TripEngine.start / stop wiring).
// Failures are silent — heartbeats are ephemeral, the next one will
// land. Offline = nothing queued, the row goes stale and the dashboard
// filters it out via the 5-minute window.
//
// Cleanup on trip end is also fire-and-forget — if it fails, the next
// heartbeat is gone too, so the row will age out naturally.

import 'dart:async';
import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

import '../../core/secrets.dart';

/// Strip trailing slash + optional trailing `/rest/v1` from
/// [kSupabaseUrl] so callers can paste either form Supabase's console
/// hands out without producing a double-prefixed path. Duplicates the
/// same logic in UploadWorker so this file doesn't need to widen the
/// visibility of UploadWorker's `@visibleForTesting` helper.
String _normalizedSupabaseBase() {
  var s = kSupabaseUrl.trim();
  while (s.endsWith('/')) {
    s = s.substring(0, s.length - 1);
  }
  if (s.endsWith('/rest/v1')) {
    s = s.substring(0, s.length - '/rest/v1'.length);
  }
  return s;
}

class ActiveTripClient {
  ActiveTripClient._({http.Client? httpClient})
      : _http = httpClient ?? http.Client();

  static ActiveTripClient? _instance;
  static ActiveTripClient get instance =>
      _instance ??= ActiveTripClient._();

  /// Test-only injection point. Resets via [resetForTests].
  @visibleForTesting
  static void debugConfigure({required http.Client httpClient}) {
    _instance = ActiveTripClient._(httpClient: httpClient);
  }

  @visibleForTesting
  static void resetForTests() {
    _instance = null;
  }

  final http.Client _http;

  /// UPSERT the heartbeat row. `on_conflict=driver_id` + the
  /// `Prefer: resolution=merge-duplicates` header tells PostgREST to
  /// overwrite the existing row's mutable fields when a heartbeat for
  /// the same driver already exists.
  Future<void> heartbeat({
    required String driverId,
    required String fleetId,
    required DateTime startedAt,
    required double distanceKm,
    double? lastLat,
    double? lastLng,
  }) async {
    if (kSupabaseUrl.isEmpty || kSupabaseAnonKey.isEmpty) return;
    final url = Uri.parse(
      '${_normalizedSupabaseBase()}'
      '/rest/v1/active_trips?on_conflict=driver_id',
    );
    final body = jsonEncode({
      'driver_id': driverId,
      'fleet_id': fleetId,
      'started_at': startedAt.toUtc().toIso8601String(),
      'distance_km': distanceKm,
      'last_lat': lastLat,
      'last_lng': lastLng,
      'last_heartbeat_at': DateTime.now().toUtc().toIso8601String(),
    });
    try {
      final resp = await _http
          .post(
            url,
            headers: {
              'Content-Type': 'application/json',
              'apikey': kSupabaseAnonKey,
              'Authorization': 'Bearer $kSupabaseAnonKey',
              'Prefer': 'resolution=merge-duplicates,return=minimal',
            },
            body: body,
          )
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        debugPrint(
            'ActiveTripClient.heartbeat: HTTP ${resp.statusCode}: '
            '${resp.body.length > 120 ? '${resp.body.substring(0, 120)}…' : resp.body}');
      }
    } catch (e) {
      // Heartbeats are best-effort — the next one will land. No retry,
      // no queue, no fanfare.
      debugPrint('ActiveTripClient.heartbeat threw: $e');
    }
  }

  /// Cleanup on trip end. Best-effort — the row will age out via the
  /// dashboard's 5-minute staleness filter if this fails.
  Future<void> end({required String driverId}) async {
    if (kSupabaseUrl.isEmpty || kSupabaseAnonKey.isEmpty) return;
    final url = Uri.parse(
      '${_normalizedSupabaseBase()}'
      '/rest/v1/active_trips?driver_id=eq.$driverId',
    );
    try {
      await _http.delete(
        url,
        headers: {
          'apikey': kSupabaseAnonKey,
          'Authorization': 'Bearer $kSupabaseAnonKey',
          'Prefer': 'return=minimal',
        },
      ).timeout(const Duration(seconds: 8));
    } catch (e) {
      debugPrint('ActiveTripClient.end threw: $e');
    }
  }
}
