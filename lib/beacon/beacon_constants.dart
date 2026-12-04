// THE DriveIn beacon UUID — every DriveIn vehicle beacon (ESP32
// prototype today, coin-cell production later) advertises exactly
// this proximity UUID. Major = fleet id, Minor = vehicle id.
//
// The scanner filters on this UUID and processes nothing else:
// privacy (we never look at third-party beacons) + battery (matcher
// rejects foreign advertisements in one comparison).
//
// Mirrored (byte-reversed — see hardware/README.md endianness note)
// in hardware/drivein_beacon/drivein_beacon.ino. Change BOTH or
// detection breaks.

/// Canonical big-endian form, uppercase, with dashes.
const String kDriveInBeaconUuid = 'A7E3D5C1-4B2F-4E8A-9D06-3F1B8C2A6E54';

/// Feature flag pref key — the entire beacon path is dormant unless
/// this is true. Default OFF: no scans, no UI, no bindings, zero
/// behaviour change for current users. Toggled from the Beta Testing
/// screen (dev surface, hidden on Play installs).
const String kBeaconPrototypePref = 'beacon_prototype_enabled';
