// FleetJoinClient — resolve + invite-claim parsing (migration 018).
//
// Pure HTTP-layer tests via MockClient: no Supabase, no prefs. The
// commit() side effect and the join-screen flow aren't covered here;
// what matters is that the wire formats map onto the sealed results
// exactly, because the join gate branches on them.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:drivein/services/upload/fleet_join.dart';

http.Response _ok(Object body) => http.Response(jsonEncode(body), 200,
    headers: {'content-type': 'application/json'});

void main() {
  tearDown(FleetJoinClient.resetForTests);

  group('resolve', () {
    test('parses require_invite = true', () async {
      FleetJoinClient.debugConfigure(
        httpClient: MockClient((req) async => _ok([
              {
                'id': 'f-1',
                'name': 'Acme Fleet',
                'require_invite': true,
              }
            ])),
      );
      final r = await FleetJoinClient.instance.resolve('K7N3PQ');
      expect(r, isA<FleetJoinSuccess>());
      final s = r as FleetJoinSuccess;
      expect(s.fleetId, 'f-1');
      expect(s.fleetName, 'Acme Fleet');
      expect(s.requireInvite, isTrue);
    });

    test('missing require_invite column (pre-018 backend) → false',
        () async {
      FleetJoinClient.debugConfigure(
        httpClient: MockClient(
            (req) async => _ok([{'id': 'f-1', 'name': 'Acme Fleet'}])),
      );
      final r = await FleetJoinClient.instance.resolve('K7N3PQ');
      expect((r as FleetJoinSuccess).requireInvite, isFalse);
    });

    test('empty result → not found', () async {
      FleetJoinClient.debugConfigure(
        httpClient: MockClient((req) async => _ok([])),
      );
      expect(await FleetJoinClient.instance.resolve('ZZZZZZ'),
          isA<FleetJoinNotFound>());
    });
  });

  group('claimInvite', () {
    Future<InviteClaimResult> claim(Object responseBody,
        {String code = 'ABCD2345'}) {
      FleetJoinClient.debugConfigure(
        httpClient: MockClient((req) async {
          // The RPC contract: code goes up trimmed + uppercased.
          final body = jsonDecode(req.body) as Map<String, dynamic>;
          expect(body['p_code'], code.trim().toUpperCase());
          expect(body['p_fleet_id'], 'f-1');
          expect(body['p_device_id'], 'd-1');
          return _ok(responseBody);
        }),
      );
      return FleetJoinClient.instance
          .claimInvite(fleetId: 'f-1', deviceId: 'd-1', code: code);
    }

    test('claimed → success with manager name', () async {
      final r = await claim([
        {'status': 'claimed', 'driver_name': 'Ramesh Kumar'}
      ]);
      expect(r, isA<InviteClaimSuccess>());
      expect((r as InviteClaimSuccess).driverName, 'Ramesh Kumar');
    });

    test('already_registered → reinstall fast path', () async {
      final r = await claim([
        {'status': 'already_registered', 'driver_name': 'Ramesh Kumar'}
      ], code: '');
      expect(r, isA<InviteClaimAlreadyRegistered>());
      expect(
          (r as InviteClaimAlreadyRegistered).driverName, 'Ramesh Kumar');
    });

    test('invite_required → prompts for code', () async {
      final r = await claim([
        {'status': 'invite_required', 'driver_name': null}
      ], code: '');
      expect(r, isA<InviteClaimRequired>());
    });

    test('invalid → rejected code', () async {
      final r = await claim([
        {'status': 'invalid', 'driver_name': null}
      ]);
      expect(r, isA<InviteClaimInvalid>());
    });

    test('lowercase input is uppercased on the wire', () async {
      final r = await claim([
        {'status': 'claimed', 'driver_name': 'X'}
      ], code: 'abcd2345');
      expect(r, isA<InviteClaimSuccess>());
    });

    test('HTTP error → InviteClaimError', () async {
      FleetJoinClient.debugConfigure(
        httpClient:
            MockClient((req) async => http.Response('boom', 500)),
      );
      final r = await FleetJoinClient.instance
          .claimInvite(fleetId: 'f-1', deviceId: 'd-1', code: 'ABCD2345');
      expect(r, isA<InviteClaimError>());
    });

    test('unknown status → InviteClaimError', () async {
      final r = await claim([
        {'status': 'wat', 'driver_name': null}
      ]);
      expect(r, isA<InviteClaimError>());
    });
  });
}
