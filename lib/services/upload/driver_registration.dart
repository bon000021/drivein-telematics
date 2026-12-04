// Driver self-registration — the phone creates its OWN drivers row
// when it joins a fleet, closing the gap where the device-derived
// driver_id and the dashboard's driver records were never linked
// (previously reconciled by hand in SQL per device).
//
// The row is inserted with approval_status = 'pending'; migration 016's
// RLS makes 'pending' the ONLY value an anon insert can carry, so a
// tampered client cannot self-approve. The fleet manager approves (or
// deactivates) the driver from the dashboard's Drivers page.
//
// Re-install / re-join safety: the insert goes up with PostgREST's
// on-conflict-do-nothing (`resolution=ignore-duplicates` on id), so a
// device whose row already exists — from a previous install or created
// by the manager with a matching id — is a clean no-op needing only
// INSERT permission. anon deliberately has no UPDATE on drivers.
//
// Failure handling: best-effort at join time; `ensureDriverRegistered`
// re-attempts on every app start until the success flag is set. Trips
// recorded before registration succeeds would fail their driver FK on
// upload, but sit safely in the retry queue until it does.

import 'dart:convert';

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:shared_preferences/shared_preferences.dart';

import '../../core/prefs.dart';
import '../../core/secrets.dart';
import 'fleet_identity.dart';
import 'upload_worker.dart';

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

/// Outcome of a self-registration attempt.
enum SelfRegisterOutcome {
  /// Row is durably on the backend — created now, or this device's
  /// row already existed (drivers_pkey conflict = same device).
  registered,

  /// Migration 020's unique index rejected the insert: an ACTIVE
  /// driver with this name + phone already exists in the fleet on a
  /// DIFFERENT device. The join UI blocks on this and tells the
  /// driver to see their fleet manager.
  duplicatePerson,

  /// Transient / unknown failure — retried on next app start.
  failed,
}

/// Pure response classifier, pinned by tests. The two 23505 cases are
/// distinguished by constraint name in the PostgREST error message:
/// `drivers_pkey` = same device re-registering (success);
/// `drivers_fleet_name_phone_uidx` = same person on another device
/// (migration 020 — real duplicate). An unrecognised 23505 defaults
/// to registered, preserving pre-020 behavior.
@visibleForTesting
SelfRegisterOutcome classifyRegisterResponse(int statusCode, String body) {
  if (statusCode >= 200 && statusCode < 300) {
    return SelfRegisterOutcome.registered;
  }
  if (statusCode == 409 && body.contains('23505')) {
    if (body.contains('drivers_fleet_name_phone_uidx')) {
      return SelfRegisterOutcome.duplicatePerson;
    }
    return SelfRegisterOutcome.registered;
  }
  return SelfRegisterOutcome.failed;
}

/// POST the device's driver row (pending) to the backend.
Future<SelfRegisterOutcome> selfRegisterDriver() async {
  if (kSupabaseUrl.isEmpty || kSupabaseAnonKey.isEmpty) {
    return SelfRegisterOutcome.failed;
  }
  try {
    final identity = await loadFleetIdentity();
    if (!identity.isReadyForUpload) {
      return SelfRegisterOutcome.failed; // no fleet joined yet
    }

    final prefs = await SharedPreferences.getInstance();
    final first = prefs.getString(kUserFirstNamePref) ?? kDefaultFirstName;
    final last = prefs.getString(kUserLastNamePref) ?? kDefaultLastName;
    // Skipped registration → no name on file. Register as 'Driver' so
    // the manager's pending row is never blank; they can rename at
    // approval time (drivers.name is NOT NULL on the backend).
    final composed = '$first $last'.trim();
    final name = composed.isEmpty ? 'Driver' : composed;
    final phone = prefs.getString(kUserPhonePref)?.trim();

    // Plain INSERT — deliberately NOT PostgREST's
    // `on_conflict=id` + `resolution=ignore-duplicates`. That variant
    // internally reads the row back, which needs SELECT rights anon
    // doesn't have, so it 401s with an RLS violation on EVERY device
    // (discovered 2026-07-12; self-registration had never actually
    // worked). A duplicate-key 409 means the row already exists
    // (previous install / manager pre-created) — that IS success.
    final url = Uri.parse('${_normalizedSupabaseBase()}/rest/v1/drivers');
    final resp = await http
        .post(
          url,
          headers: {
            'Content-Type': 'application/json',
            'apikey': kSupabaseAnonKey,
            'Authorization': 'Bearer $kSupabaseAnonKey',
            'Prefer': 'return=minimal',
          },
          body: jsonEncode({
            'id': identity.driverId,
            'fleet_id': identity.fleetId,
            'name': name,
            'phone': (phone == null || phone.isEmpty) ? null : phone,
            'vehicle_class': identity.vehicleClass,
            'approval_status': 'pending',
          }),
        )
        .timeout(const Duration(seconds: 10));

    final outcome = classifyRegisterResponse(resp.statusCode, resp.body);
    switch (outcome) {
      case SelfRegisterOutcome.registered:
        await prefs.setBool(kDriverSelfRegisteredPref, true);
      case SelfRegisterOutcome.duplicatePerson:
        debugPrint('selfRegisterDriver: duplicate name+phone in fleet '
            '(drivers_fleet_name_phone_uidx)');
      case SelfRegisterOutcome.failed:
        debugPrint('selfRegisterDriver: HTTP ${resp.statusCode}: '
            '${resp.body.length > 150 ? '${resp.body.substring(0, 150)}…' : resp.body}');
    }
    return outcome;
  } catch (e) {
    debugPrint('selfRegisterDriver threw: $e');
    return SelfRegisterOutcome.failed;
  }
}

/// App-start retry hook: if a fleet is joined but the registration
/// success flag was never set (POST failed at join time, or the app
/// predates self-registration), try again. No-op otherwise.
///
/// On a fresh SUCCESS, immediately drains the upload queue with
/// backoff bypassed: queued trips that spent days failing on the
/// missing-driver FK became uploadable the instant the row landed,
/// and their accumulated backoff would otherwise delay them up to
/// another hour for no reason.
Future<void> ensureDriverRegistered() async {
  final prefs = await SharedPreferences.getInstance();
  final fleetId = prefs.getString(kFleetIdPref);
  if (fleetId == null || fleetId.isEmpty) return;
  if (prefs.getBool(kDriverSelfRegisteredPref) ?? false) return;
  final outcome = await selfRegisterDriver();
  if (outcome == SelfRegisterOutcome.registered) {
    await UploadWorker.instance.runOnce(ignoreBackoff: true);
  }
  // duplicatePerson: leave the flag unset. Retries on later starts
  // fail the same way cheaply; resolution is the manager's (rename /
  // deactivate the conflicting row), after which a retry lands.
}
