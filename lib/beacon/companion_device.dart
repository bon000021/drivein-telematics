// Companion Device Manager bridge — the One UI Doze countermeasure.
//
// The 2026-07-13 decisive drive proved Samsung freezes sensors + GPS
// mid-trip even on a Play-installed, Doze-whitelisted, standby-
// exempted, Unrestricted build. The one background-exemption class
// One UI reliably honors is COMPANION DEVICES (its own watch
// ecosystem depends on it). Pairing the app with the in-vehicle
// DriveIn beacon via CDM claims that class:
//
//   - one-time system dialog per vehicle ("DriveIn wants to connect
//     to your beacon") — no settings spelunking
//   - REQUEST_COMPANION_RUN_IN_BACKGROUND +
//     USE_DATA_IN_BACKGROUND take effect once an association exists
//   - presence observation doubles as the Phase 2 auto-start hook
//
// Channel name must match MainActivity.kt's `companionChannel`.
// All methods are safe on unsupported devices (return null/false/[]).

import 'package:flutter/services.dart';

class CompanionDevice {
  CompanionDevice._();

  static const _channel = MethodChannel('drivein/companion_device');

  /// Launches the system pairing dialog scoped to DriveIn beacons
  /// (UUID-filtered scan; any vehicle major/minor matches). Resolves
  /// with the beacon's MAC on success, null when the user cancels or
  /// CDM is unavailable. Throws PlatformException with code
  /// 'not_found' when no beacon is in range when the scan times out.
  static Future<String?> associate() async {
    return _channel.invokeMethod<String>('associate');
  }

  /// DEBUG: pair with ANY nearby BLE device (no beacon filter). The
  /// Doze-immunity exemption comes from the association existing, not
  /// from which device — so this proves whether CDM beats One UI Doze
  /// using any phone / earbuds / watch on hand, decoupled from
  /// sourcing a working DriveIn beacon.
  static Future<String?> associateAny() async {
    return _channel.invokeMethod<String>('associateAny');
  }

  /// MACs of the app's current CDM associations. Non-empty means the
  /// exemption class is active.
  static Future<List<String>> associations() async {
    final raw = await _channel.invokeMethod<List<Object?>>('getAssociations');
    return raw?.whereType<String>().toList() ?? const [];
  }

  /// Re-arm presence observation (e.g. on app start) for an existing
  /// association. Best-effort.
  static Future<bool> startObserving(String mac) async {
    return await _channel
            .invokeMethod<bool>('startObserving', {'mac': mac}) ??
        false;
  }

  /// Removes the association (and stops observing). The exemption
  /// class is lost once no associations remain.
  static Future<bool> disassociate(String mac) async {
    return await _channel
            .invokeMethod<bool>('disassociate', {'mac': mac}) ??
        false;
  }
}
