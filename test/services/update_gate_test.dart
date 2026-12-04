// Forced-update gate — fetchMinSupportedBuild wire contract.
//
// The gate's promise is FAIL-OPEN: only a well-formed config row may
// ever produce a non-null floor. Every failure shape (HTTP error,
// empty result, malformed value) must return null, because null is
// what lets a driver with no signal keep recording.

import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:drivein/screens/update_required_screen.dart';

http.Response _ok(Object body) => http.Response(jsonEncode(body), 200,
    headers: {'content-type': 'application/json'});

void main() {
  test('parses a valid floor', () async {
    final client = MockClient((req) async {
      expect(req.url.path, endsWith('/rest/v1/app_config'));
      expect(req.url.queryParameters['key'], 'eq.min_supported_build');
      return _ok([{'value': '2'}]);
    });
    expect(await fetchMinSupportedBuild(client: client), 2);
  });

  test('missing row (pre-019 backend) → null', () async {
    final client = MockClient((req) async => _ok([]));
    expect(await fetchMinSupportedBuild(client: client), isNull);
  });

  test('HTTP error → null (fail open)', () async {
    final client = MockClient((req) async => http.Response('boom', 500));
    expect(await fetchMinSupportedBuild(client: client), isNull);
  });

  test('malformed value → null (fail open)', () async {
    final client = MockClient((req) async => _ok([{'value': 'soon™'}]));
    expect(await fetchMinSupportedBuild(client: client), isNull);
  });

  test('network exception → null (fail open)', () async {
    final client = MockClient((req) async => throw Exception('no route'));
    expect(await fetchMinSupportedBuild(client: client), isNull);
  });
}
