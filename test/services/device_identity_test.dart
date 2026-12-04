// Pin the (ANDROID_ID → UUID) mapping so a refactor of the derivation
// can't silently rotate every driver_id in the field. If a future
// change forces the mapping to move (e.g. salt bump for security
// reasons), update this golden test and document the migration.

import 'package:flutter_test/flutter_test.dart';

import 'package:drivein/services/upload/device_identity.dart';

void main() {
  group('DeviceIdentity.uuidForAndroidId', () {
    test('produces a stable UUID for the same input', () {
      final a = DeviceIdentity.uuidForAndroidId('abc123def456');
      final b = DeviceIdentity.uuidForAndroidId('abc123def456');
      expect(a, b);
    });

    test('different ANDROID_IDs produce different UUIDs', () {
      final a = DeviceIdentity.uuidForAndroidId('abc123def456');
      final b = DeviceIdentity.uuidForAndroidId('abc123def457');
      expect(a, isNot(b));
    });

    test('output is a well-formed UUID string (8-4-4-4-12 hex)', () {
      final id = DeviceIdentity.uuidForAndroidId('abc123def456');
      // Regex per RFC 4122 hyphenated form, case-insensitive.
      final uuidRe = RegExp(
        r'^[0-9a-f]{8}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{4}-[0-9a-f]{12}$',
        caseSensitive: false,
      );
      expect(uuidRe.hasMatch(id), isTrue, reason: 'got: $id');
    });

    test('version + variant bits are set correctly', () {
      final id = DeviceIdentity.uuidForAndroidId('abc123def456');
      // 13th hex char (after 2 hyphens at positions 8 and 13) is the
      // version nibble. We set it to 5.
      expect(id[14], '5', reason: 'version nibble should be 5');
      // 17th hex char (after the next hyphen at 18) is the variant
      // nibble. RFC 4122 requires it to be 8, 9, a, or b.
      expect('89ab'.contains(id[19]), isTrue,
          reason: 'variant nibble should be one of 8/9/a/b — got ${id[19]}');
    });

    test('GOLDEN: known ANDROID_ID maps to fixed UUID', () {
      // If this assertion ever changes, EVERY existing driver_id on
      // EVERY phone in the field will rotate — they will all stop
      // matching their Supabase `drivers` rows. That's catastrophic
      // for an in-production fleet. Update only with a deliberate
      // migration plan documented in the commit message.
      expect(
        DeviceIdentity.uuidForAndroidId('0123456789abcdef'),
        '5d5c2385-725d-5dc1-9649-975658e60240',
      );
    });
  });
}
