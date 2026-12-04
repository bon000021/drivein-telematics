import 'dart:convert';

import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';

import 'package:drivein/services/speed_limit/osm_speed_limit_provider.dart';

http.Response _ok(Map<String, dynamic> body) =>
    http.Response(jsonEncode(body), 200);

void main() {
  group('OsmSpeedLimitProvider.parseMaxspeed', () {
    test('plain integer km/h', () {
      expect(OsmSpeedLimitProvider.parseMaxspeed('50'), 50);
    });

    test('km/h with explicit unit', () {
      expect(OsmSpeedLimitProvider.parseMaxspeed('80 kph'), 80);
      expect(OsmSpeedLimitProvider.parseMaxspeed('80 km/h'), 80);
      expect(OsmSpeedLimitProvider.parseMaxspeed('80 kmh'), 80);
    });

    test('mph converts to km/h', () {
      expect(OsmSpeedLimitProvider.parseMaxspeed('30 mph'), 48);
      expect(OsmSpeedLimitProvider.parseMaxspeed('60 mph'), 97);
    });

    test('zone references return null', () {
      expect(OsmSpeedLimitProvider.parseMaxspeed('IN:urban'), isNull);
      expect(OsmSpeedLimitProvider.parseMaxspeed('DE:rural'), isNull);
    });

    test('non-numeric tokens return null', () {
      expect(OsmSpeedLimitProvider.parseMaxspeed('signals'), isNull);
      expect(OsmSpeedLimitProvider.parseMaxspeed('variable'), isNull);
      expect(OsmSpeedLimitProvider.parseMaxspeed('none'), isNull);
      expect(OsmSpeedLimitProvider.parseMaxspeed('walk'), isNull);
    });

    test('empty and whitespace return null', () {
      expect(OsmSpeedLimitProvider.parseMaxspeed(''), isNull);
      expect(OsmSpeedLimitProvider.parseMaxspeed('  '), isNull);
    });

    test('garbage returns null', () {
      expect(OsmSpeedLimitProvider.parseMaxspeed('asdf'), isNull);
      expect(OsmSpeedLimitProvider.parseMaxspeed('50x'), isNull);
    });
  });

  group('OsmSpeedLimitProvider.getSpeedLimitKmh', () {
    test('returns parsed maxspeed when tag is present', () async {
      final client = MockClient((req) async => _ok({
            'elements': [
              {
                'type': 'way',
                'id': 1,
                'tags': {'highway': 'primary', 'maxspeed': '60'},
              }
            ]
          }));
      final p = OsmSpeedLimitProvider(client: client);
      expect(await p.getSpeedLimitKmh(12.9, 77.6), 60);
    });

    test('falls back to road-class default when maxspeed missing', () async {
      final client = MockClient((req) async => _ok({
            'elements': [
              {
                'type': 'way',
                'id': 2,
                'tags': {'highway': 'residential'},
              }
            ]
          }));
      final p = OsmSpeedLimitProvider(
        client: client,
        fallbackByHighwayClass: const {'residential': 40},
      );
      expect(await p.getSpeedLimitKmh(12.9, 77.6), 40);
    });

    test('returns null when no way and no fallback match', () async {
      final client = MockClient((req) async => _ok({'elements': []}));
      final p = OsmSpeedLimitProvider(client: client);
      expect(await p.getSpeedLimitKmh(12.9, 77.6), isNull);
    });

    test('ignores zone-reference maxspeed and falls back', () async {
      final client = MockClient((req) async => _ok({
            'elements': [
              {
                'type': 'way',
                'id': 3,
                'tags': {'highway': 'tertiary', 'maxspeed': 'IN:urban'},
              }
            ]
          }));
      final p = OsmSpeedLimitProvider(
        client: client,
        fallbackByHighwayClass: const {'tertiary': 60},
      );
      expect(await p.getSpeedLimitKmh(12.9, 77.6), 60);
    });

    test('prefers way with parseable maxspeed over tagged-only neighbour',
        () async {
      final client = MockClient((req) async => _ok({
            'elements': [
              {
                'type': 'way',
                'id': 4,
                'tags': {'highway': 'service'},
              },
              {
                'type': 'way',
                'id': 5,
                'tags': {'highway': 'primary', 'maxspeed': '70'},
              },
            ]
          }));
      final p = OsmSpeedLimitProvider(
        client: client,
        fallbackByHighwayClass: const {'service': 30, 'primary': 80},
      );
      expect(await p.getSpeedLimitKmh(12.9, 77.6), 70);
    });

    test('prefers higher road class when all lack maxspeed', () async {
      final client = MockClient((req) async => _ok({
            'elements': [
              {
                'type': 'way',
                'id': 6,
                'tags': {'highway': 'service'},
              },
              {
                'type': 'way',
                'id': 7,
                'tags': {'highway': 'primary'},
              },
            ]
          }));
      final p = OsmSpeedLimitProvider(
        client: client,
        fallbackByHighwayClass: const {'service': 30, 'primary': 80},
      );
      expect(await p.getSpeedLimitKmh(12.9, 77.6), 80);
    });

    test('HTTP 500 returns null', () async {
      final client = MockClient((req) async => http.Response('', 500));
      final p = OsmSpeedLimitProvider(client: client);
      expect(await p.getSpeedLimitKmh(12.9, 77.6), isNull);
    });

    test('malformed JSON returns null', () async {
      final client = MockClient((req) async => http.Response('not json', 200));
      final p = OsmSpeedLimitProvider(client: client);
      expect(await p.getSpeedLimitKmh(12.9, 77.6), isNull);
    });

    test('timeout returns null (does not throw)', () async {
      final client = MockClient((req) async {
        await Future<void>.delayed(const Duration(milliseconds: 100));
        return _ok({'elements': []});
      });
      final p = OsmSpeedLimitProvider(
        client: client,
        timeout: const Duration(milliseconds: 10),
      );
      expect(await p.getSpeedLimitKmh(12.9, 77.6), isNull);
    });

    test('sends the configured User-Agent header', () async {
      String? capturedUa;
      final client = MockClient((req) async {
        capturedUa = req.headers['user-agent'] ?? req.headers['User-Agent'];
        return _ok({'elements': []});
      });
      final p = OsmSpeedLimitProvider(
        client: client,
        userAgent: 'UnitTest/9.9 (contact@example.com)',
      );
      await p.getSpeedLimitKmh(12.9, 77.6);
      expect(capturedUa, 'UnitTest/9.9 (contact@example.com)');
    });
  });
}
