// Preflight permission stamp — captured once at trip start and written
// into the trip CSV's header so every drive self-documents the exact
// permission/config state it ran under.
//
// Why this exists: the background-reliability investigation (May-July
// 2026) had to RECONSTRUCT which permissions were held on each historical
// drive from session notes — "was the whitelist actually granted that
// day?" — because nothing logged it. The config-vs-outcome table that
// decides architecture questions must never again rely on human memory.
//
// Format (single line, key=value, parse-friendly):
//   bgloc=always loc=whileInUse whitelist=true notif=granted
//   installer=sideload sdk=33
//
// Fields:
//   bgloc     always | denied | permanentlyDenied | unknown
//             (ACCESS_BACKGROUND_LOCATION — the load-bearing one)
//   loc       always | whileInUse | denied | deniedForever | unknown
//             (foreground location, from Geolocator)
//   whitelist true | false  (ignoreBatteryOptimizations held)
//   notif     granted | denied | permanentlyDenied | unknown
//   installer play | sideload | <raw package> | n/a | unknown
//   sdk       Android API level (33 = Android 13, 34 = Android 14)
//
// Every field degrades to a safe value on error — a stamp failure must
// never take down trip start. Worst case the header says stamp=error.

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:permission_handler/permission_handler.dart';

import '../battery_optimization/battery_optimization.dart';
import 'native_permission_settings.dart';

Future<String> capturePermissionStamp() async {
  try {
    final results = await Future.wait([
      Permission.locationAlways.status,
      Geolocator.checkPermission(),
      BatteryOptimization.isWhitelisted(),
      Permission.notification.status,
      NativePermissionSettings.installerSource(),
      NativePermissionSettings.androidSdkInt(),
    ]);
    final bgStatus = results[0] as PermissionStatus;
    final loc = results[1] as LocationPermission;
    final whitelist = results[2] as bool;
    final notif = results[3] as PermissionStatus;
    final installer = results[4] as String;
    final sdk = results[5] as int;

    final bgLabel = bgStatus.isGranted
        ? 'always'
        : bgStatus.isPermanentlyDenied
            ? 'permanentlyDenied'
            : bgStatus.isDenied
                ? 'denied'
                : 'unknown';
    final locLabel = switch (loc) {
      LocationPermission.always => 'always',
      LocationPermission.whileInUse => 'whileInUse',
      LocationPermission.denied => 'denied',
      LocationPermission.deniedForever => 'deniedForever',
      LocationPermission.unableToDetermine => 'unknown',
    };
    final notifLabel = notif.isGranted
        ? 'granted'
        : notif.isPermanentlyDenied
            ? 'permanentlyDenied'
            : notif.isDenied
                ? 'denied'
                : 'unknown';

    return 'bgloc=$bgLabel loc=$locLabel whitelist=$whitelist '
        'notif=$notifLabel installer=$installer sdk=$sdk';
  } catch (e) {
    debugPrint('capturePermissionStamp failed: $e');
    return 'stamp=error';
  }
}
