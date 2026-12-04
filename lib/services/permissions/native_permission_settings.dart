// Native bridge to Android intents that deep-link past the app-info root
// directly into the Permissions section. Saves the user ~1 tap when they
// have to grant background location (or any other permanently-denied
// permission) via Settings.
//
// Why this exists: Android 11+ removed the inline "Allow all the time"
// dialog for ACCESS_BACKGROUND_LOCATION. The only path is through
// Settings, and `openAppSettings()` (from permission_handler) lands at
// the app's info overview — from there the user navigates Permissions →
// Location → Allow all the time. This bridge fires
// `ACTION_MANAGE_APP_PERMISSIONS` which most stock Android devices and
// modern Samsung One UI honor by opening the Permissions list directly,
// shaving the first tap.
//
// On iOS this falls through to permission_handler's openAppSettings,
// since iOS deep-links app settings via a single URL scheme already.

import 'dart:io';

import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart' as ph;

class NativePermissionSettings {
  NativePermissionSettings._();

  /// Must match the channel name registered in
  /// `android/app/src/main/kotlin/.../MainActivity.kt`.
  static const _channel = MethodChannel('drivein/permission_settings');

  /// Opens the app's Permissions section directly on Android (one tap
  /// shallower than [openAppSettings]), or falls back to the standard
  /// app-info page if the OEM doesn't honor the deeper intent. On iOS
  /// or any other platform, delegates to permission_handler's
  /// [openAppSettings] which opens the iOS app settings URL.
  ///
  /// Returns true if the request was dispatched successfully (whether
  /// or not it hit the deep page or the fallback). Returns false only
  /// when the platform channel call itself threw.
  static Future<bool> openLocationPermissionPage() async {
    if (!Platform.isAndroid) {
      return ph.openAppSettings();
    }
    try {
      // The native method returns true on deep-link success, false on
      // fall-back to app-info — we don't differentiate at this layer
      // because both are "the user is now somewhere they can grant it".
      await _channel.invokeMethod<bool>('openAppPermissionsPage');
      return true;
    } on PlatformException {
      // Channel error (very rare — usually only happens during hot
      // restart with stale Dart code). Last-resort fall back to the
      // permission_handler path.
      return ph.openAppSettings();
    }
  }

  /// The device's Android API level (e.g. 33 for Android 13, 34 for
  /// Android 14). Returns a large number on non-Android platforms so
  /// version-gated Android-only behaviour is skipped cleanly. Cached
  /// by the caller — the value never changes within a session.
  ///
  /// Drives the conditional background-location requirement: pre-34
  /// devices need ACCESS_BACKGROUND_LOCATION to keep recording through
  /// screen-off; 34+ devices get it from the foreground service alone.
  static Future<int> androidSdkInt() async {
    if (!Platform.isAndroid) return 100000;
    try {
      final v = await _channel.invokeMethod<int>('getSdkInt');
      return v ?? 0;
    } on PlatformException {
      // Unknown → assume the conservative (older) path so we don't
      // accidentally skip a permission the device actually needs.
      return 0;
    }
  }

  /// Package name of whatever installed this app, normalised to a short
  /// label for the CSV permission stamp: "play" (com.android.vending),
  /// "sideload" (null installer — adb / file manager), or the raw
  /// package name for anything else (Galaxy Store, Amazon, etc.).
  /// Distinguishes Play-installed drives (Never-sleeping list reachable,
  /// gentler One UI treatment) from sideloaded ones in reliability data.
  static Future<String> installerSource() async {
    if (!Platform.isAndroid) return 'n/a';
    try {
      final raw =
          await _channel.invokeMethod<String?>('getInstallerPackage');
      if (raw == null || raw.isEmpty) return 'sideload';
      if (raw == 'com.android.vending') return 'play';
      return raw;
    } on PlatformException {
      return 'unknown';
    }
  }
}
