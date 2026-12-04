// Resolves a short fleet join code (e.g. "K7N3PQ") to a fleet UUID by
// calling the `resolve_fleet_join_code` RPC on Supabase. The RPC is
// SECURITY DEFINER + grant-execute to anon — see migration 013 for
// the threat model. On success, persists the resolved UUID as
// [kFleetIdPref] so the rest of the app (UploadWorker, ActiveTripClient,
// TripEngine) immediately picks it up.

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/prefs.dart';
import '../../core/secrets.dart';

/// Strip trailing slash + optional trailing `/rest/v1` from
/// [kSupabaseUrl]. Same logic as elsewhere — inlined to avoid widening
/// the `@visibleForTesting` helper on UploadWorker.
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

/// Outcome of the join-code resolution attempt. Surfaces the
/// fleet name + id on success so the UI can confirm before
/// committing the pref.
sealed class FleetJoinResult {
  const FleetJoinResult();
}

class FleetJoinSuccess extends FleetJoinResult {
  final String fleetId;
  final String fleetName;
  /// Migration 018: fleet demands a manager-issued invite code at join.
  /// False when the backend predates the migration (column absent).
  final bool requireInvite;
  const FleetJoinSuccess({
    required this.fleetId,
    required this.fleetName,
    this.requireInvite = false,
  });
}

class FleetJoinNotFound extends FleetJoinResult {
  const FleetJoinNotFound();
}

class FleetJoinError extends FleetJoinResult {
  final String message;
  const FleetJoinError(this.message);
}

/// Outcome of `claim_driver_invite` (migration 018).
sealed class InviteClaimResult {
  const InviteClaimResult();
}

/// Device already has an active driver row in this fleet — reinstall /
/// rejoin. No invite needed; [driverName] is the manager's record.
class InviteClaimAlreadyRegistered extends InviteClaimResult {
  final String? driverName;
  const InviteClaimAlreadyRegistered({this.driverName});
}

/// Invite matched: driver row created APPROVED with the
/// manager-entered [driverName].
class InviteClaimSuccess extends InviteClaimResult {
  final String? driverName;
  const InviteClaimSuccess({this.driverName});
}

/// No code supplied and the device isn't registered — show the
/// invite-code input.
class InviteClaimRequired extends InviteClaimResult {
  const InviteClaimRequired();
}

/// Code doesn't match an open, unexpired invite for this fleet.
class InviteClaimInvalid extends InviteClaimResult {
  const InviteClaimInvalid();
}

class InviteClaimError extends InviteClaimResult {
  final String message;
  const InviteClaimError(this.message);
}

class FleetJoinClient {
  FleetJoinClient._({http.Client? httpClient})
      : _http = httpClient ?? http.Client();

  static FleetJoinClient? _instance;
  static FleetJoinClient get instance =>
      _instance ??= FleetJoinClient._();

  @visibleForTesting
  static void debugConfigure({required http.Client httpClient}) {
    _instance = FleetJoinClient._(httpClient: httpClient);
  }

  @visibleForTesting
  static void resetForTests() {
    _instance = null;
  }

  final http.Client _http;

  /// Lookup the code, returning the matching fleet's id + name.
  /// Caller decides whether to commit the pref via [commit] — keeps
  /// the network call separate from the side effect so the UI can
  /// show a "Found: Acme Fleet — Confirm?" step.
  Future<FleetJoinResult> resolve(String code) async {
    final trimmed = code.trim().toUpperCase();
    if (trimmed.isEmpty) {
      return const FleetJoinError('Code is required.');
    }
    if (kSupabaseUrl.isEmpty || kSupabaseAnonKey.isEmpty) {
      return const FleetJoinError('Backend not configured.');
    }
    final url = Uri.parse(
      '${_normalizedSupabaseBase()}/rest/v1/rpc/resolve_fleet_join_code',
    );
    try {
      final resp = await _http
          .post(
            url,
            headers: {
              'Content-Type': 'application/json',
              'apikey': kSupabaseAnonKey,
              'Authorization': 'Bearer $kSupabaseAnonKey',
            },
            body: jsonEncode({'code': trimmed}),
          )
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        return FleetJoinError(
            'HTTP ${resp.statusCode}: ${_excerpt(resp.body)}');
      }
      final parsed = jsonDecode(resp.body);
      if (parsed is! List || parsed.isEmpty) {
        return const FleetJoinNotFound();
      }
      final row = parsed.first as Map<String, dynamic>;
      final id = row['id'] as String?;
      final name = row['name'] as String?;
      if (id == null || id.isEmpty || name == null) {
        return const FleetJoinError('Unexpected backend response.');
      }
      return FleetJoinSuccess(
        fleetId: id,
        fleetName: name,
        requireInvite: row['require_invite'] as bool? ?? false,
      );
    } catch (e) {
      debugPrint('FleetJoinClient.resolve threw: $e');
      return FleetJoinError(e.toString());
    }
  }

  /// Claim a manager-issued invite for [fleetId] on behalf of this
  /// device (migration 018 RPC). Pass an empty [code] to probe for the
  /// reinstall fast path — the backend answers `already_registered`
  /// when this device already has an active driver row in the fleet,
  /// or `invite_required` when it doesn't and a code is needed.
  Future<InviteClaimResult> claimInvite({
    required String fleetId,
    required String deviceId,
    required String code,
  }) async {
    if (kSupabaseUrl.isEmpty || kSupabaseAnonKey.isEmpty) {
      return const InviteClaimError('Backend not configured.');
    }
    final url = Uri.parse(
      '${_normalizedSupabaseBase()}/rest/v1/rpc/claim_driver_invite',
    );
    try {
      final resp = await _http
          .post(
            url,
            headers: {
              'Content-Type': 'application/json',
              'apikey': kSupabaseAnonKey,
              'Authorization': 'Bearer $kSupabaseAnonKey',
            },
            body: jsonEncode({
              'p_fleet_id': fleetId,
              'p_device_id': deviceId,
              'p_code': code.trim().toUpperCase(),
            }),
          )
          .timeout(const Duration(seconds: 8));
      if (resp.statusCode < 200 || resp.statusCode >= 300) {
        return InviteClaimError(
            'HTTP ${resp.statusCode}: ${_excerpt(resp.body)}');
      }
      final parsed = jsonDecode(resp.body);
      if (parsed is! List || parsed.isEmpty) {
        return const InviteClaimError('Unexpected backend response.');
      }
      final row = parsed.first as Map<String, dynamic>;
      final name = row['driver_name'] as String?;
      switch (row['status'] as String?) {
        case 'already_registered':
          return InviteClaimAlreadyRegistered(driverName: name);
        case 'claimed':
          return InviteClaimSuccess(driverName: name);
        case 'invite_required':
          return const InviteClaimRequired();
        case 'invalid':
          return const InviteClaimInvalid();
        default:
          return const InviteClaimError('Unexpected backend response.');
      }
    } catch (e) {
      debugPrint('FleetJoinClient.claimInvite threw: $e');
      return InviteClaimError(e.toString());
    }
  }

  /// Persist the resolved fleet id so UploadWorker + heartbeat pick
  /// it up on next read. Idempotent.
  Future<void> commit(String fleetId) async {
    final prefs = await SharedPreferences.getInstance();
    await prefs.setString(kFleetIdPref, fleetId);
  }

  static String _excerpt(String body) =>
      body.length > 120 ? '${body.substring(0, 120)}…' : body;
}
