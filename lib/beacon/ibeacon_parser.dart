// Pure iBeacon advertisement parser. No BLE dependencies — takes the
// raw manufacturer-data bytes a scanner hands us and returns a parsed
// advert, or null when the bytes aren't a DriveIn iBeacon frame.
// Fully unit-tested (test/beacon/ibeacon_parser_test.dart).
//
// iBeacon manufacturer-data layout (after the Apple company id, which
// scanner APIs strip into a map key):
//   [0]      0x02        iBeacon type
//   [1]      0x15        payload length (21)
//   [2..17]  UUID        16 bytes, big-endian per spec
//   [18..19] Major       uint16 big-endian
//   [20..21] Minor       uint16 big-endian
//   [22]     TxPower     int8, calibrated RSSI @ 1 m
//
// UUID matching accepts BOTH byte orders. The ESP32 Arduino BLE
// library historically writes the proximity UUID little-endian while
// the spec says big-endian; production beacons are big-endian. By
// accepting both we are immune to the classic prototype-vs-production
// endianness trap — worst case a foreign beacon whose UUID happens to
// be OUR UUID reversed would match, which is a non-concern (we own
// both readings of the identifier).

import 'dart:typed_data';

class IBeaconAdvert {
  /// Canonical uppercase-dashed UUID as parsed (big-endian read).
  final String uuid;
  final int major;
  final int minor;
  final int txPower; // dBm at 1 m, signed
  const IBeaconAdvert({
    required this.uuid,
    required this.major,
    required this.minor,
    required this.txPower,
  });
}

/// Apple's BLE company identifier — iBeacon frames ride under it.
const int kAppleCompanyId = 0x004C;

/// Parse manufacturer-data bytes (value under the 0x004C key) into an
/// advert. Returns null for anything that isn't a well-formed iBeacon
/// frame. Does NOT filter by UUID — see [isDriveInBeacon].
IBeaconAdvert? parseIBeacon(List<int> data) {
  if (data.length < 23) return null;
  if (data[0] != 0x02 || data[1] != 0x15) return null;
  final bytes = Uint8List.fromList(data);
  final uuid = _formatUuid(bytes.sublist(2, 18));
  final major = (bytes[18] << 8) | bytes[19];
  final minor = (bytes[20] << 8) | bytes[21];
  final txPower = bytes[22].toSigned(8);
  return IBeaconAdvert(
      uuid: uuid, major: major, minor: minor, txPower: txPower);
}

/// True when [advert] carries THE DriveIn UUID in either byte order.
bool isDriveInBeacon(IBeaconAdvert advert, String driveInUuid) {
  final canonical = _hexOnly(driveInUuid);
  final seen = _hexOnly(advert.uuid);
  if (seen == canonical) return true;
  return seen == _reverseHexBytes(canonical);
}

String _formatUuid(Uint8List b) {
  final hex =
      b.map((x) => x.toRadixString(16).padLeft(2, '0')).join().toUpperCase();
  return '${hex.substring(0, 8)}-${hex.substring(8, 12)}-'
      '${hex.substring(12, 16)}-${hex.substring(16, 20)}-'
      '${hex.substring(20)}';
}

String _hexOnly(String uuid) => uuid.replaceAll('-', '').toUpperCase();

/// Reverse a hex string byte-wise (pairs), e.g. 'AABBCC' → 'CCBBAA'.
String _reverseHexBytes(String hex) {
  final sb = StringBuffer();
  for (var i = hex.length - 2; i >= 0; i -= 2) {
    sb.write(hex.substring(i, i + 2));
  }
  return sb.toString();
}
