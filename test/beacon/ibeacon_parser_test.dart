import 'package:flutter_test/flutter_test.dart';

import 'package:drivein/beacon/beacon_constants.dart';
import 'package:drivein/beacon/ibeacon_parser.dart';

/// Build a well-formed iBeacon manufacturer-data payload.
List<int> _frame({
  required List<int> uuidBytes,
  required int major,
  required int minor,
  int txPower = -59,
}) {
  assert(uuidBytes.length == 16);
  return [
    0x02, 0x15,
    ...uuidBytes,
    (major >> 8) & 0xFF, major & 0xFF,
    (minor >> 8) & 0xFF, minor & 0xFF,
    txPower & 0xFF,
  ];
}

List<int> _uuidToBytes(String uuid) {
  final hex = uuid.replaceAll('-', '');
  return [
    for (var i = 0; i < 32; i += 2) int.parse(hex.substring(i, i + 2), radix: 16),
  ];
}

void main() {
  final driveInBytes = _uuidToBytes(kDriveInBeaconUuid);

  group('parseIBeacon', () {
    test('parses a canonical frame', () {
      final advert = parseIBeacon(
          _frame(uuidBytes: driveInBytes, major: 7, minor: 42));
      expect(advert, isNotNull);
      expect(advert!.uuid, kDriveInBeaconUuid);
      expect(advert.major, 7);
      expect(advert.minor, 42);
      expect(advert.txPower, -59);
    });

    test('major/minor are big-endian uint16', () {
      final advert = parseIBeacon(
          _frame(uuidBytes: driveInBytes, major: 0x0102, minor: 0xFFFE));
      expect(advert!.major, 258);
      expect(advert.minor, 65534);
    });

    test('rejects wrong type byte', () {
      final f = _frame(uuidBytes: driveInBytes, major: 1, minor: 1);
      f[0] = 0x03;
      expect(parseIBeacon(f), isNull);
    });

    test('rejects wrong length byte', () {
      final f = _frame(uuidBytes: driveInBytes, major: 1, minor: 1);
      f[1] = 0x14;
      expect(parseIBeacon(f), isNull);
    });

    test('rejects short payloads', () {
      expect(parseIBeacon([0x02, 0x15, 0x00]), isNull);
      expect(parseIBeacon(const []), isNull);
    });
  });

  group('isDriveInBeacon', () {
    test('matches canonical byte order', () {
      final advert = parseIBeacon(
          _frame(uuidBytes: driveInBytes, major: 1, minor: 1))!;
      expect(isDriveInBeacon(advert, kDriveInBeaconUuid), isTrue);
    });

    test('matches BYTE-REVERSED order (ESP32 endianness trap)', () {
      final advert = parseIBeacon(_frame(
          uuidBytes: driveInBytes.reversed.toList(), major: 1, minor: 1))!;
      expect(isDriveInBeacon(advert, kDriveInBeaconUuid), isTrue);
    });

    test('rejects a foreign UUID', () {
      final foreign = _uuidToBytes('11111111-2222-3333-4444-555555555555');
      final advert =
          parseIBeacon(_frame(uuidBytes: foreign, major: 1, minor: 1))!;
      expect(isDriveInBeacon(advert, kDriveInBeaconUuid), isFalse);
    });
  });
}
