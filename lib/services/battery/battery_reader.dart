// Battery telemetry for the trip CSV. Captured at trip start and end
// so the reliability analysis can quantify the media-keepalive power
// cost (drain %/hour) alongside the gap diagnostics. Uses the existing
// native battery_optimization channel — see MainActivity's
// getBatteryStatus handler.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

class BatteryStatus {
  /// Battery percent 0..100, or -1 if unknown.
  final int level;

  /// True while plugged in / charging (a charging trip's drain figure
  /// is meaningless, so the CSV notes it).
  final bool charging;

  /// Instantaneous current in microamps (negative = discharging on most
  /// devices; 0 when the hardware doesn't report it).
  final int currentNowUa;

  const BatteryStatus({
    required this.level,
    required this.charging,
    required this.currentNowUa,
  });

  static const unknown =
      BatteryStatus(level: -1, charging: false, currentNowUa: 0);
}

class BatteryReader {
  BatteryReader._();

  static const _channel = MethodChannel('drivein/battery_optimization');

  /// Best-effort battery snapshot. Never throws — returns [unknown] on
  /// any failure or non-Android platform so it can't disrupt a trip.
  static Future<BatteryStatus> read() async {
    if (!defaultTargetPlatform.toString().contains('android')) {
      // Non-Android (iOS/tests): skip cleanly.
    }
    try {
      final m = await _channel
          .invokeMapMethod<String, dynamic>('getBatteryStatus');
      if (m == null) return BatteryStatus.unknown;
      return BatteryStatus(
        level: (m['level'] as int?) ?? -1,
        charging: (m['charging'] as bool?) ?? false,
        currentNowUa: (m['currentNowUa'] as int?) ?? 0,
      );
    } catch (e) {
      debugPrint('BatteryReader.read failed: $e');
      return BatteryStatus.unknown;
    }
  }
}
