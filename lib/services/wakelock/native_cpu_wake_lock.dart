// Native bridge to acquire / release a PARTIAL_WAKE_LOCK during trip
// recording. Keeps the CPU awake so the Dart isolate (where sensors_plus
// accel/gyro callbacks fire) doesn't get suspended by Android Doze when
// the screen turns off. Lets the screen dim and sleep normally — unlike
// the wakelock_plus package, which kept the SCREEN awake as the
// mechanism for preventing Doze. That worked but burnt battery.
//
// On iOS this is a no-op for now; the geolocator foreground service
// configured via AppleSettings.allowBackgroundLocationUpdates handles
// the equivalent role on iOS.

import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class NativeCpuWakeLock {
  NativeCpuWakeLock._();

  /// Channel name must match the registration in
  /// `android/app/src/main/kotlin/.../MainActivity.kt`.
  static const _channel = MethodChannel('drivein/cpu_wake_lock');

  /// Acquire the wake lock. Idempotent — repeat calls while held do
  /// nothing. Returns false on platforms that aren't Android (iOS uses
  /// AppleSettings instead) so callers can no-op cleanly.
  static Future<bool> acquire() async {
    if (!Platform.isAndroid) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('acquire');
      return ok ?? false;
    } on PlatformException catch (e) {
      debugPrint('NativeCpuWakeLock.acquire failed: $e');
      return false;
    }
  }

  /// Release the wake lock. Safe to call when not held.
  static Future<bool> release() async {
    if (!Platform.isAndroid) return false;
    try {
      final ok = await _channel.invokeMethod<bool>('release');
      return ok ?? false;
    } on PlatformException catch (e) {
      debugPrint('NativeCpuWakeLock.release failed: $e');
      return false;
    }
  }
}
