// Fleet pipeline identity loader.
//
// `driver_id` is derived from the device's ANDROID_ID via
// DeviceIdentity.derivedDriverId() and cached in SharedPreferences,
// so the id stays the same across app uninstalls / "Clear data" /
// signature-mismatch reinstalls on the same device. See
// device_identity.dart for the derivation + stability matrix.
//
// `fleet_id` is set manually for now via the Beta Testing dev field;
// a future onboarding flow will resolve it from a join code or
// partner-issued JWT.
//
// The worker treats a missing `fleet_id` as "don't upload" — there's
// no point POSTing orphaned data to the backend.

import 'package:shared_preferences/shared_preferences.dart';

import '../../core/prefs.dart';
import 'device_identity.dart';

class FleetIdentity {
  final String driverId;
  final String? fleetId;
  final String vehicleClass;
  const FleetIdentity({
    required this.driverId,
    required this.fleetId,
    required this.vehicleClass,
  });

  bool get isReadyForUpload => fleetId != null && fleetId!.isNotEmpty;
}

/// Reads driver/fleet identity from prefs. Generates and persists a
/// `driver_id` on first call if one isn't set yet. Safe to call from
/// startup paths and from the upload worker.
///
/// `vehicleClass` falls back to [kVehicleClassDefault] ('car') when
/// the pref is unset or contains a value not in [kVehicleClassOptions]
/// — defensive against corrupt prefs.
Future<FleetIdentity> loadFleetIdentity() async {
  final prefs = await SharedPreferences.getInstance();
  String? driverId = prefs.getString(kDriverIdPref);
  if (driverId == null || driverId.isEmpty) {
    // Derive from ANDROID_ID so the id survives uninstall / clear data
    // / debug→release reinstalls. First-install case + recovery from
    // any pref-wipe both land here; both produce the same id on the
    // same device. iOS falls back to a random v4 UUID inside
    // [DeviceIdentity.derivedDriverId] until we wire IDFV.
    driverId = await DeviceIdentity.derivedDriverId();
    await prefs.setString(kDriverIdPref, driverId);
  }
  final fleetId = prefs.getString(kFleetIdPref);
  final rawClass = prefs.getString(kVehicleClassPref);
  final vehicleClass = (rawClass != null &&
          kVehicleClassOptions.contains(rawClass))
      ? rawClass
      : kVehicleClassDefault;
  return FleetIdentity(
    driverId: driverId,
    fleetId: (fleetId != null && fleetId.isNotEmpty) ? fleetId : null,
    vehicleClass: vehicleClass,
  );
}
