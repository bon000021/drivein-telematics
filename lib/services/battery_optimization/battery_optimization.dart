// Native bridge to Android's battery-optimisation allowlist + the
// OEM-specific "never sleeping apps" / "auto-start" screens.
//
// Why this exists: even with our PARTIAL_WAKE_LOCK held during a trip,
// aggressive OEMs (Samsung One UI, Xiaomi MIUI, Oppo/Realme ColorOS,
// Vivo Funtouch) can still suspend the Dart isolate when the screen is
// locked unless the app is explicitly added to their kill-list whitelist.
// Real-driving CSVs from beta showed Doze kicking in within minutes of
// screen-off — exactly what this whitelist prevents. The standard
// ACTION_REQUEST_IGNORE_BATTERY_OPTIMIZATIONS dialog covers stock Android
// + Samsung implicitly; the OEM deep-link is the manual escape hatch for
// the rest.
//
// On iOS this is a no-op — iOS's background-location entitlement and
// foreground-service equivalent already handle the role; there's no
// per-OEM kill list to whitelist against.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// OEMs that require a separate manual step beyond the standard
/// ignoreBatteryOptimizations whitelist. Used by the permissions UI to
/// decide whether to show the "Open OEM settings" secondary button.
enum BatteryOemFamily {
  stock, // Pixel, Android One, OnePlus recent — standard whitelist is enough
  samsung, // One UI — request dialog implicitly adds to Never-sleeping
  xiaomi, // MIUI / Redmi / Poco — needs PowerKeeper hidden-apps + autostart
  oppo, // ColorOS / Realme — needs startup-apps manager
  vivo, // Funtouch / iQOO — needs background-startup manager
  unknown,
}

class BatteryOptimization {
  BatteryOptimization._();

  /// Channel name must match the registration in
  /// `android/app/src/main/kotlin/.../MainActivity.kt`.
  static const _channel = MethodChannel('drivein/battery_optimization');

  /// Returns the raw `Build.MANUFACTURER` string (lowercase). On non-Android
  /// platforms returns an empty string.
  static Future<String> getManufacturer() async {
    if (!Platform.isAndroid) return '';
    try {
      final raw = await _channel.invokeMethod<String>('getManufacturer');
      return (raw ?? '').toLowerCase();
    } on PlatformException catch (e) {
      debugPrint('BatteryOptimization.getManufacturer failed: $e');
      return '';
    }
  }

  /// Classifies the device's manufacturer into one of the known OEM
  /// families. Used by the UI to decide whether the standard whitelist
  /// is sufficient (stock / samsung) or an OEM deep-link is also needed
  /// (xiaomi / oppo / vivo).
  static Future<BatteryOemFamily> getOemFamily() async {
    if (!Platform.isAndroid) return BatteryOemFamily.stock;
    final m = await getManufacturer();
    if (m.isEmpty) return BatteryOemFamily.unknown;
    if (m.contains('samsung')) return BatteryOemFamily.samsung;
    if (m.contains('xiaomi') || m.contains('redmi') || m.contains('poco')) {
      return BatteryOemFamily.xiaomi;
    }
    if (m.contains('oppo') || m.contains('realme')) {
      return BatteryOemFamily.oppo;
    }
    if (m.contains('vivo') || m.contains('iqoo')) return BatteryOemFamily.vivo;
    if (m.contains('google') || m.contains('oneplus') || m.contains('nothing')) {
      return BatteryOemFamily.stock;
    }
    return BatteryOemFamily.unknown;
  }

  /// True when the app is on the system-level battery-optimisation
  /// allowlist (`PowerManager.isIgnoringBatteryOptimizations`). On iOS or
  /// non-Android, returns true so the UI treats the step as satisfied.
  static Future<bool> isWhitelisted() async {
    if (!Platform.isAndroid) return true;
    try {
      final ok = await _channel.invokeMethod<bool>(
        'isIgnoringBatteryOptimizations',
      );
      return ok ?? false;
    } on PlatformException catch (e) {
      debugPrint('BatteryOptimization.isWhitelisted failed: $e');
      return false;
    }
  }

  /// Pops the standard Android "Allow {app} to ignore battery
  /// optimisations?" dialog. On Samsung One UI this also implicitly adds
  /// the app to "Apps that won't be put to sleep". Returns true if the
  /// dialog launched, false if the system rejected the intent (very
  /// rare). Caller should re-check [isWhitelisted] after the user
  /// returns to the app.
  static Future<bool> requestWhitelist() async {
    if (!Platform.isAndroid) return true;
    try {
      final ok = await _channel.invokeMethod<bool>(
        'requestIgnoreBatteryOptimizations',
      );
      return ok ?? false;
    } on PlatformException catch (e) {
      debugPrint('BatteryOptimization.requestWhitelist failed: $e');
      return false;
    }
  }

  /// Opens the OEM-specific "never sleeping apps" / "auto-start manager"
  /// settings page for the user to manually whitelist DriveIn. Used as
  /// the manual escape hatch on Xiaomi MIUI / Oppo / Realme / Vivo where
  /// the standard whitelist alone doesn't prevent the OEM kill-list from
  /// suspending the app.
  ///
  /// Returns true if an OEM-specific page launched, false if we had to
  /// fall back to the generic battery-optimisation list or app-info
  /// page. Either way the user lands somewhere they can act on.
  static Future<bool> openOemSettings() async {
    if (!Platform.isAndroid) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('openOemBatterySettings');
      return ok ?? false;
    } on PlatformException catch (e) {
      debugPrint('BatteryOptimization.openOemSettings failed: $e');
      return false;
    }
  }
}
