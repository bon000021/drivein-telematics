import 'package:flutter_test/flutter_test.dart';

import 'package:drivein/services/speed_limit/cached_speed_limit_provider.dart';
import 'package:drivein/services/speed_limit/speed_limit_cache.dart';

import 'mock_providers.dart';

void main() {
  group('CachedSpeedLimitProvider', () {
    test('cache miss falls through to upstream and stores the result',
        () async {
      final upstream = MockSpeedLimitProvider(defaultLimit: 60);
      final cache = InMemorySpeedLimitCache();
      final p = CachedSpeedLimitProvider(upstream: upstream, cache: cache);

      expect(await p.getSpeedLimitKmh(12.9123456, 77.6123456), 60);
      expect(upstream.calls.length, 1);
      expect(cache.size, 1);
    });

    test('cache hit within TTL does not call upstream', () async {
      final upstream = MockSpeedLimitProvider(defaultLimit: 60);
      final cache = InMemorySpeedLimitCache();
      final p = CachedSpeedLimitProvider(upstream: upstream, cache: cache);

      await p.getSpeedLimitKmh(12.9123, 77.6123);
      await p.getSpeedLimitKmh(12.9123, 77.6123);
      expect(upstream.calls.length, 1);
    });

    test('rounds lat/lng to configured precision so nearby points collide',
        () async {
      final upstream = MockSpeedLimitProvider(defaultLimit: 60);
      final cache = InMemorySpeedLimitCache();
      final p = CachedSpeedLimitProvider(upstream: upstream, cache: cache);

      // Both points round to (12.9123, 77.6123) at 4 decimals.
      await p.getSpeedLimitKmh(12.91231, 77.61231);
      await p.getSpeedLimitKmh(12.91234, 77.61234);
      expect(upstream.calls.length, 1);
    });

    test('positive entry older than positiveTtl triggers refetch', () async {
      final upstream = MockSpeedLimitProvider(defaultLimit: 60);
      var now = DateTime(2026, 1, 1);
      final cache = InMemorySpeedLimitCache(now: () => now);
      final p = CachedSpeedLimitProvider(
        upstream: upstream,
        cache: cache,
        positiveTtl: const Duration(days: 30),
        negativeTtl: const Duration(days: 7),
        now: () => now,
      );

      await p.getSpeedLimitKmh(12.9, 77.6);
      now = now.add(const Duration(days: 31));
      await p.getSpeedLimitKmh(12.9, 77.6);
      expect(upstream.calls.length, 2);
    });

    test('negative entry respects the shorter negativeTtl', () async {
      final upstream = MockSpeedLimitProvider(defaultLimit: null);
      var now = DateTime(2026, 1, 1);
      final cache = InMemorySpeedLimitCache(now: () => now);
      final p = CachedSpeedLimitProvider(
        upstream: upstream,
        cache: cache,
        positiveTtl: const Duration(days: 30),
        negativeTtl: const Duration(days: 7),
        now: () => now,
      );

      await p.getSpeedLimitKmh(12.9, 77.6);

      // 6 days later — still within negativeTtl, no refetch.
      now = now.add(const Duration(days: 6));
      await p.getSpeedLimitKmh(12.9, 77.6);
      expect(upstream.calls.length, 1);

      // 8 days — negative entry expired, refetch.
      now = now.add(const Duration(days: 2));
      await p.getSpeedLimitKmh(12.9, 77.6);
      expect(upstream.calls.length, 2);
    });

    test('caches null (negative) results, not just positive ones', () async {
      final upstream = MockSpeedLimitProvider(defaultLimit: null);
      final cache = InMemorySpeedLimitCache();
      final p = CachedSpeedLimitProvider(upstream: upstream, cache: cache);

      expect(await p.getSpeedLimitKmh(12.9, 77.6), isNull);
      expect(await p.getSpeedLimitKmh(12.9, 77.6), isNull);
      expect(upstream.calls.length, 1); // second call served from cache
    });

    test('writes the sourceLabel into cache', () async {
      final upstream = MockSpeedLimitProvider(defaultLimit: 80);
      final cache = InMemorySpeedLimitCache();
      final p = CachedSpeedLimitProvider(
        upstream: upstream,
        cache: cache,
        sourceLabel: 'TestSource',
      );

      await p.getSpeedLimitKmh(12.9, 77.6);
      final rec = await cache.lookup(12.9, 77.6);
      expect(rec?.source, 'TestSource');
      expect(rec?.limitKmh, 80);
    });
  });
}
