// classifyRegisterResponse — the join gate branches on this, so the
// three-way split is pinned:
//   drivers_pkey 23505        → same device re-registering → success
//   name_phone_uidx 23505     → same PERSON, different device → block
//   anything else non-2xx     → transient failure → retry later

import 'package:flutter_test/flutter_test.dart';

import 'package:drivein/services/upload/driver_registration.dart';

void main() {
  const pkeyBody =
      '{"code":"23505","message":"duplicate key value violates unique '
      'constraint \\"drivers_pkey\\""}';
  const dupBody =
      '{"code":"23505","message":"duplicate key value violates unique '
      'constraint \\"drivers_fleet_name_phone_uidx\\""}';

  test('2xx → registered', () {
    expect(classifyRegisterResponse(201, ''),
        SelfRegisterOutcome.registered);
  });

  test('pkey conflict (same device) → registered', () {
    expect(classifyRegisterResponse(409, pkeyBody),
        SelfRegisterOutcome.registered);
  });

  test('name+phone conflict (same person, other device) → duplicate', () {
    expect(classifyRegisterResponse(409, dupBody),
        SelfRegisterOutcome.duplicatePerson);
  });

  test('unrecognised 23505 defaults to registered (pre-020 behavior)', () {
    expect(classifyRegisterResponse(409, '{"code":"23505"}'),
        SelfRegisterOutcome.registered);
  });

  test('FK violation 23503 → failed, never duplicate', () {
    expect(classifyRegisterResponse(409, '{"code":"23503"}'),
        SelfRegisterOutcome.failed);
  });

  test('RLS / server errors → failed', () {
    expect(classifyRegisterResponse(401, '{"code":"42501"}'),
        SelfRegisterOutcome.failed);
    expect(classifyRegisterResponse(500, 'boom'),
        SelfRegisterOutcome.failed);
  });
}
