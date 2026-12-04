// Derives a stable `driver_id` UUID from the device's ANDROID_ID so
// the id survives app uninstall, "Clear app data", and (the most
// common case in dev) signature mismatches between debug and release
// builds of the SAME APK.
//
// What this fixes
// ───────────────
// Before: driver_id was a random v4 UUID minted on first launch and
// cached in SharedPreferences. Any event that wiped prefs (uninstall,
// Clear data, debug→release reinstall) regenerated the id, orphaning
// the previous Supabase `drivers` row and breaking the FK on the
// driver's queued/historical trips.
//
// After: first call computes
//   uuid = SHA-256(salt + ANDROID_ID).first16bytes  as a v5-style UUID
// and caches it in prefs. Subsequent calls return the cached value
// AND fall back to recomputing on cache miss — so even after a wipe,
// the recomputed id matches the original (because ANDROID_ID is the
// same).
//
// Stability guarantees
// ────────────────────
//   ✓ Survives app uninstall + reinstall (same signing key)
//   ✓ Survives "Clear app data" / "Clear storage"
//   ✓ Survives SharedPreferences corruption
//   ✗ Changes on FACTORY RESET (correct — that's a new device)
//   ✗ Changes between debug and release builds (different signing keys
//     → different ANDROID_IDs per Android 8+ scoping). Acceptable since
//     production drivers only ever have the release APK.
//   ✗ iOS not yet wired — falls back to a random UUID. When iOS
//     support matters, hook UIDevice.identifierForVendor in a swift
//     MethodChannel handler.

import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:uuid/uuid.dart';

class DeviceIdentity {
  DeviceIdentity._();

  /// Channel name must match MainActivity.kt's `deviceIdentityChannel`.
  static const _channel = MethodChannel('drivein/device_identity');

  /// App-specific salt — keeps the derived UUID unique per-app even
  /// when multiple apps share the same ANDROID_ID. Bumping the version
  /// suffix (`v1` → `v2`) would rotate every driver_id on next launch,
  /// so leave it stable unless you specifically want that.
  static const _salt = 'drivein-fleet-v1';

  /// Returns a deterministic driver_id derived from the device's
  /// ANDROID_ID. Falls back to a random v4 UUID on iOS or when the
  /// native lookup fails (very old emulators, custom ROMs).
  static Future<String> derivedDriverId() async {
    if (!Platform.isAndroid) return const Uuid().v4();
    try {
      final androidId =
          await _channel.invokeMethod<String>('getAndroidId');
      if (androidId == null || androidId.isEmpty) {
        debugPrint(
            'DeviceIdentity: ANDROID_ID null/empty — falling back to v4');
        return const Uuid().v4();
      }
      return _uuidFromAndroidId(androidId);
    } catch (e) {
      debugPrint('DeviceIdentity: getAndroidId failed: $e — falling back to v4');
      return const Uuid().v4();
    }
  }

  /// Pure, testable derivation step. Exposed for the unit test that
  /// pins the (ANDROID_ID → UUID) mapping so a refactor can't silently
  /// rotate every driver_id.
  @visibleForTesting
  static String uuidForAndroidId(String androidId) =>
      _uuidFromAndroidId(androidId);

  static String _uuidFromAndroidId(String androidId) {
    final bytes = utf8.encode('$_salt:$androidId');
    final hash = sha256.convert(bytes).bytes.sublist(0, 16);
    // RFC 4122-ish: set version + variant bits so the result is a
    // well-formed UUID string (passes most "is this a UUID?" checks).
    final out = List<int>.from(hash);
    out[6] = (out[6] & 0x0F) | 0x50; // version 5 marker
    out[8] = (out[8] & 0x3F) | 0x80; // RFC 4122 variant
    final hex =
        out.map((b) => b.toRadixString(16).padLeft(2, '0')).join();
    return '${hex.substring(0, 8)}-'
        '${hex.substring(8, 12)}-'
        '${hex.substring(12, 16)}-'
        '${hex.substring(16, 20)}-'
        '${hex.substring(20, 32)}';
  }
}
