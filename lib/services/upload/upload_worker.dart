// Background worker that drains the `pending_uploads` table by POSTing
// each queued trip-summary JSON to the Supabase REST endpoint.
//
// Trigger surface (wired in main.dart + trip_engine.dart):
//   - On app start (after the DB opens).
//   - After every TripEngine.stop() that successfully enqueues.
//   - Every 5 minutes while the app is open (a Timer.periodic in main).
//
// Retry policy:
//   - On HTTP 2xx → delete the row.
//   - On any failure → increment `attempts`, stamp `last_attempt_at`,
//     leave the row. The worker skips a row on subsequent passes if the
//     backoff window (2^attempts minutes, capped at 60) hasn't elapsed.
//   - After 20 attempts, the row is left alone forever (no further
//     attempts). A future cleanup task can purge or quarantine these.
//
// Connectivity:
//   - Skips entirely while offline (connectivity_plus). The queue
//     survives offline windows — that's the point — but POSTing into
//     the void wastes battery and inflates `attempts`.
//
// Concurrency:
//   - Singleton; `runOnce()` is guarded so overlapping triggers (trip
//     end firing concurrently with the periodic timer) collapse to one
//     drain pass. The lock is in-process only; this isn't safe across
//     isolates but we don't have any.

import 'dart:convert';

import 'package:connectivity_plus/connectivity_plus.dart';
import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/db.dart';
import '../../core/prefs.dart';
import '../../core/secrets.dart';

/// Result of one drain pass. Surfaced for the Beta Testing "Flush now"
/// dev button so we can show outcome in a SnackBar.
class UploadRunResult {
  final int attempted;
  final int succeeded;
  final int failed;
  final int skippedBackoff;
  final String? skipReason;
  /// Most recent error from a failed POST in this run. Used to surface
  /// the actual HTTP status / Postgres error in the dev tile so we
  /// don't need adb logcat to debug.
  final String? lastError;
  const UploadRunResult({
    required this.attempted,
    required this.succeeded,
    required this.failed,
    required this.skippedBackoff,
    this.skipReason,
    this.lastError,
  });

  String get summary {
    if (skipReason != null) return skipReason!;
    if (attempted == 0 && skippedBackoff == 0) return 'queue empty';
    if (attempted == 0 && skippedBackoff > 0) {
      return '$skippedBackoff in backoff (waiting to retry)';
    }
    final base = '$succeeded ok / $failed failed / $skippedBackoff backoff';
    if (lastError != null) return '$base — $lastError';
    return base;
  }
}

/// Connectivity probe — returns true if the device has any usable
/// network. Injected so tests don't need to touch the platform channel.
typedef IsOnlineCheck = Future<bool> Function();

Future<bool> _defaultIsOnline() async {
  final results = await Connectivity().checkConnectivity();
  return results.any((r) => r != ConnectivityResult.none);
}

class UploadWorker {
  UploadWorker._({http.Client? httpClient, IsOnlineCheck? isOnline})
      : _http = httpClient ?? http.Client(),
        _isOnline = isOnline ?? _defaultIsOnline;

  static UploadWorker? _instance;
  static UploadWorker get instance => _instance ??= UploadWorker._();

  /// Test-only injection point. Replaces the singleton with a worker
  /// using the supplied HTTP client and connectivity probe. Call once
  /// per test in `setUp` and reset with [resetForTests] in `tearDown`.
  @visibleForTesting
  static void debugConfigure({
    required http.Client httpClient,
    required IsOnlineCheck isOnline,
  }) {
    _instance = UploadWorker._(
      httpClient: httpClient,
      isOnline: isOnline,
    );
  }

  @visibleForTesting
  static void resetForTests() {
    _instance = null;
  }

  final http.Client _http;
  final IsOnlineCheck _isOnline;
  bool _running = false;

  // Backoff: skip a row if `now - last_attempt_at < 2^attempts minutes`,
  // capped at [_maxBackoffMinutes]. There is deliberately NO give-up
  // threshold anymore (was 20 attempts until 1.0.2): the July-2026
  // registration outage proved a row can fail for DAYS through no
  // fault of its own and become uploadable the moment the backend is
  // fixed — parking it forever silently loses a driver's trip, and
  // Play builds have no manual flush. Hourly retries forever cost
  // one HTTP round-trip per row per hour while the app is open.
  static const int _maxBackoffMinutes = 60;

  /// Computes the backoff window for a row's current attempt count, in
  /// minutes. Exposed for tests so the policy stays pinned. Never
  /// null — every row stays retryable (hourly at worst).
  @visibleForTesting
  static int backoffWindowMinutes(int attempts) {
    // 2^attempts grows fast; clamp before overflowing.
    if (attempts >= 6) return _maxBackoffMinutes;
    final mins = 1 << attempts; // 1,2,4,8,16,32
    return mins > _maxBackoffMinutes ? _maxBackoffMinutes : mins;
  }

  /// True when the server says this trip_id already exists — the
  /// only possible meaning of a unique violation on a client-minted
  /// UUID. Exposed for tests so 23503 (FK, a real failure) can never
  /// silently start matching.
  @visibleForTesting
  static bool isAlreadyUploaded(int statusCode, String body) =>
      statusCode == 409 && body.contains('23505');

  /// True if the row's last_attempt_at is recent enough that we should
  /// skip it on this pass.
  @visibleForTesting
  static bool shouldSkipForBackoff({
    required int attempts,
    required DateTime? lastAttemptAt,
    required DateTime now,
  }) {
    if (attempts == 0 || lastAttemptAt == null) return false;
    final elapsed = now.difference(lastAttemptAt);
    return elapsed < Duration(minutes: backoffWindowMinutes(attempts));
  }

  /// Drains the queue once. Safe to call concurrently — overlapping
  /// invocations short-circuit.
  ///
  /// [ignoreBackoff] bypasses the exponential-backoff window check so
  /// every queued row is tried this pass. Used by the Beta Testing
  /// "Flush now" button so testers don't have to wait up to 60 min
  /// between attempts while debugging.
  Future<UploadRunResult> runOnce({bool ignoreBackoff = false}) async {
    if (_running) {
      return const UploadRunResult(
        attempted: 0, succeeded: 0, failed: 0, skippedBackoff: 0,
        skipReason: 'already running',
      );
    }
    if (kSupabaseUrl.isEmpty || kSupabaseAnonKey.isEmpty) {
      return const UploadRunResult(
        attempted: 0, succeeded: 0, failed: 0, skippedBackoff: 0,
        skipReason: 'backend not configured (secrets.dart)',
      );
    }

    _running = true;
    try {
      final online = await _isOnline();
      if (!online) {
        return const UploadRunResult(
          attempted: 0, succeeded: 0, failed: 0, skippedBackoff: 0,
          skipReason: 'offline',
        );
      }

      final rows = await DatabaseHelper.instance.getPendingUploads();
      if (rows.isEmpty) {
        return const UploadRunResult(
          attempted: 0, succeeded: 0, failed: 0, skippedBackoff: 0,
        );
      }

      final now = DateTime.now();
      int attempted = 0, succeeded = 0, failed = 0, skipped = 0;
      String? lastError;

      for (final row in rows) {
        final id = row['id'] as int;
        final attempts = row['attempts'] as int? ?? 0;
        final lastAttemptStr = row['last_attempt_at'] as String?;
        final lastAttempt = lastAttemptStr == null
            ? null
            : DateTime.tryParse(lastAttemptStr);

        if (!ignoreBackoff &&
            shouldSkipForBackoff(
              attempts: attempts,
              lastAttemptAt: lastAttempt,
              now: now,
            )) {
          skipped++;
          continue;
        }

        attempted++;
        final payloadJson = row['payload_json'] as String;
        final err = await _postOne(payloadJson);
        if (err == null) {
          succeeded++;
          await DatabaseHelper.instance.deletePendingUpload(id);
        } else {
          failed++;
          lastError = err;
          await DatabaseHelper.instance
              .markPendingUploadAttempt(id, attempts + 1);
        }
      }

      return UploadRunResult(
        attempted: attempted,
        succeeded: succeeded,
        failed: failed,
        skippedBackoff: skipped,
        lastError: lastError,
      );
    } finally {
      _running = false;
    }
  }

  /// Sends one row's JSON to the Supabase `trips` table. The payload
  /// keys already match the column names (see [buildTripPayload]), so
  /// PostgREST inserts directly. Returns null on HTTP 2xx, or a short
  /// error string (status + truncated body, or exception message) so
  /// the dev tile can show what actually went wrong.
  Future<String?> _postOne(String payloadJson) async {
    try {
      final url = Uri.parse('${_normalizedSupabaseBase()}/rest/v1/trips');
      final resp = await _http.post(
        url,
        headers: {
          'Content-Type': 'application/json',
          'apikey': kSupabaseAnonKey,
          'Authorization': 'Bearer $kSupabaseAnonKey',
          // Tell PostgREST not to send the row back — we don't need it
          // and it saves bandwidth on the response path.
          'Prefer': 'return=minimal',
        },
        body: payloadJson,
      ).timeout(const Duration(seconds: 15));
      if (resp.statusCode >= 200 && resp.statusCode < 300) {
        return null;
      }
      // At-least-once delivery: trip_id is minted on-device, so a
      // unique-key conflict can ONLY mean this exact trip already
      // landed on a previous attempt whose success response we lost
      // (timeout / process death between insert and ack). That's a
      // success — anything else keeps the row retrying forever.
      // NB: PostgREST uses 409 for FK violations (23503) too, so the
      // check keys on the Postgres error code, not the HTTP status.
      if (isAlreadyUploaded(resp.statusCode, resp.body)) {
        debugPrint('UploadWorker: duplicate trip_id (23505) — row was '
            'already uploaded; treating as success.');
        return null;
      }
      final body = resp.body.length > 200
          ? '${resp.body.substring(0, 200)}…'
          : resp.body;
      debugPrint('UploadWorker: POST failed ${resp.statusCode} $body');
      // Self-heal: an FK violation on driver_id means our drivers row
      // is missing on the backend (registration never landed, or the
      // row was hard-deleted). Clear the registered flag so
      // ensureDriverRegistered() re-creates it on next app start —
      // otherwise this device's uploads stay stranded forever.
      if (resp.body.contains('23503') &&
          resp.body.contains('trips_driver_id_fkey')) {
        final prefs = await SharedPreferences.getInstance();
        await prefs.setBool(kDriverSelfRegisteredPref, false);
        debugPrint('UploadWorker: driver FK missing — cleared '
            'registration flag for retry on next start.');
      }
      return 'HTTP ${resp.statusCode}: $body';
    } catch (e) {
      debugPrint('UploadWorker: POST threw $e');
      return 'threw: $e';
    }
  }

  /// Helper used by callers that have JSON in hand rather than from
  /// the DB (e.g. tests). Kept here so the encoding stays consistent.
  @visibleForTesting
  static String encodeForRow(Map<String, dynamic> payload) =>
      jsonEncode(payload);

  /// Strips trailing slashes and a trailing `/rest/v1` from the
  /// configured base URL so callers can paste either form Supabase's
  /// console hands out (`https://<ref>.supabase.co` or
  /// `https://<ref>.supabase.co/rest/v1/`) without producing a
  /// double-prefixed path.
  @visibleForTesting
  static String normalizeSupabaseBase(String raw) {
    var s = raw.trim();
    while (s.endsWith('/')) {
      s = s.substring(0, s.length - 1);
    }
    if (s.endsWith('/rest/v1')) {
      s = s.substring(0, s.length - '/rest/v1'.length);
    }
    return s;
  }

  String _normalizedSupabaseBase() => normalizeSupabaseBase(kSupabaseUrl);
}
