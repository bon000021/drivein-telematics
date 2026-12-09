// Foreground BLE scanner for DriveIn vehicle beacons.
//
// SCAN-MODE POLICY (the battery contract, see hardware/README.md):
//   - Scans run ONLY while a UI surface that needs them is mounted
//     (TripScreen with the beacon toggle ON, or the beacon debug
//     screen) — never in the background, never outside those.
//   - Android scan mode: LOW_POWER (the flutter_blue_plus default
//     continuous-scan mode uses opportunistic batching; we further
//     keep duty low by letting the OS batch at its default interval).
//     A ~400 ms advertiser is still seen within ~1-2 s in this mode,
//     which is fine: binding happens at trip start, not mid-corner.
//   - UUID-filtered in software immediately after parse; adverts that
//     aren't DriveIn iBeacon frames are dropped before any further
//     processing (privacy: third-party beacons are never inspected
//     beyond the reject check).
//
// RSSI smoothing: exponential moving average (alpha 0.3) per
// (fleet, vehicle) so the strongest-RSSI vehicle pick doesn't flap on
// per-advert jitter (±6 dB is normal).
//
// Everything here is inert unless constructed — construction is gated
// on kBeaconPrototypePref by the callers. Toggle OFF → this file's
// code never runs.

import 'dart:async';

import 'package:flutter/foundation.dart';
import 'package:flutter_blue_plus/flutter_blue_plus.dart';
import 'package:permission_handler/permission_handler.dart';

import 'beacon_constants.dart';
import 'ibeacon_parser.dart';
import 'vehicle_binder.dart';

class BeaconScanner extends ChangeNotifier {
  /// Live sightings keyed by (fleetId << 16 | vehicleId). Values carry
  /// smoothed RSSI + last-seen. Read by the debug screen (full list)
  /// and by TripScreen (through [currentBinding]).
  final Map<int, BeaconSighting> _sightings = {};

  StreamSubscription<List<ScanResult>>? _resultsSub;
  bool _running = false;
  String? lastError;

  static const double _emaAlpha = 0.3;

  List<BeaconSighting> get sightings {
    final now = DateTime.now();
    final fresh = _sightings.values
        .where((s) => now.difference(s.lastSeen) <= kSightingMaxAge)
        .toList()
      ..sort((a, b) => b.rssi.compareTo(a.rssi));
    return fresh;
  }

  /// Strongest fresh sighting as a binding, or null. Snapshotted by
  /// TripScreen at the moment the trip starts.
  VehicleBinding? get currentBinding =>
      pickVehicle(sightings, now: DateTime.now());

  bool get isRunning => _running;

  /// Request BT permission + start scanning. Safe to call repeatedly.
  /// Returns false (with [lastError] set) when Bluetooth is off or
  /// permission was denied — callers surface that on the debug screen
  /// only; the trip flow just proceeds beaconless.
  Future<bool> start() async {
    if (_running) return true;
    try {
      // Android 12+: BLUETOOTH_SCAN (declared neverForLocation) AND
      // BLUETOOTH_CONNECT — flutter_blue_plus refuses startScan
      // without CONNECT too (field-verified on One UI 5: PlatformException
      // "BLUETOOTH_CONNECT required to scan devices"). Older Androids
      // fall back to legacy BT permissions implicitly granted at
      // install; scan also needs location ON pre-12, which DriveIn
      // already requires for its core function.
      final statuses = await [
        Permission.bluetoothScan,
        Permission.bluetoothConnect,
      ].request();
      final denied = statuses.values
          .any((s) => s.isDenied || s.isPermanentlyDenied);
      if (denied) {
        lastError = 'Bluetooth permission denied';
        return false;
      }
      if (await FlutterBluePlus.adapterState.first !=
          BluetoothAdapterState.on) {
        lastError = 'Bluetooth is off';
        return false;
      }

      _resultsSub = FlutterBluePlus.onScanResults.listen(_onResults,
          onError: (Object e) {
        lastError = '$e';
        notifyListeners();
      });
      await FlutterBluePlus.startScan(
        continuousUpdates: true,
        removeIfGone: const Duration(seconds: 15),
        androidScanMode: AndroidScanMode.lowPower,
      );
      _running = true;
      lastError = null;
      notifyListeners();
      return true;
    } catch (e) {
      lastError = '$e';
      debugPrint('BeaconScanner.start failed: $e');
      notifyListeners();
      return false;
    }
  }

  Future<void> stop() async {
    if (!_running) return;
    _running = false;
    await _resultsSub?.cancel();
    _resultsSub = null;
    try {
      await FlutterBluePlus.stopScan();
    } catch (_) {}
    notifyListeners();
  }

  void _onResults(List<ScanResult> results) {
    var changed = false;
    for (final r in results) {
      // TEMP diagnostic (beacon bring-up): log every manufacturer
      // advertisement so we can see what the ESP32 actually emits.
      for (final entry in r.advertisementData.manufacturerData.entries) {
        final hex = entry.value
            .map((b) => b.toRadixString(16).padLeft(2, '0'))
            .join();
        debugPrint('BEACONDBG mfgId=0x${entry.key.toRadixString(16)} '
            'len=${entry.value.length} data=$hex rssi=${r.rssi}');
      }
      final mfg = r.advertisementData.manufacturerData[kAppleCompanyId];
      if (mfg == null) continue;
      final advert = parseIBeacon(mfg);
      if (advert == null) continue;
      if (!isDriveInBeacon(advert, kDriveInBeaconUuid)) continue;

      final key = (advert.major << 16) | advert.minor;
      final prev = _sightings[key];
      final smoothed = prev == null
          ? r.rssi.toDouble()
          : prev.rssi + _emaAlpha * (r.rssi - prev.rssi);
      _sightings[key] = BeaconSighting(
        fleetId: advert.major,
        vehicleId: advert.minor,
        rssi: smoothed,
        lastSeen: DateTime.now(),
      );
      changed = true;
    }
    if (changed) notifyListeners();
  }

  @override
  void dispose() {
    stop();
    super.dispose();
  }
}
