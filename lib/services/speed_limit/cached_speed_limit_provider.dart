// Decorator that fronts any [SpeedLimitProvider] with a cache. This is
// what scoring code actually receives via DI; the OSM class stays focused
// on HTTP + parsing. Cache keys are rounded lat/lng (no provider-specific
// ids), so swapping the upstream provider doesn't invalidate the cache.
//
// TTLs:
//   - Positive lookups: 30 days. Speed limits rarely change.
//   - Negative lookups (null): 7 days. Missing `maxspeed` tags get added
//     over time; re-check sooner so we pick up OSM updates.

import 'speed_limit_cache.dart';
import 'speed_limit_provider.dart';

class CachedSpeedLimitProvider implements SpeedLimitProvider {
  final SpeedLimitProvider upstream;
  final SpeedLimitCache cache;
  final Duration positiveTtl;
  final Duration negativeTtl;
  final int precisionDecimals;
  final String sourceLabel;
  final DateTime Function() _now;

  CachedSpeedLimitProvider({
    required this.upstream,
    required this.cache,
    this.positiveTtl = const Duration(days: 30),
    this.negativeTtl = const Duration(days: 7),
    this.precisionDecimals = 4,
    String? sourceLabel,
    DateTime Function()? now,
  })  : sourceLabel = sourceLabel ?? upstream.runtimeType.toString(),
        _now = now ?? DateTime.now;

  @override
  Future<int?> getSpeedLimitKmh(double lat, double lng) async {
    final latKey = _round(lat);
    final lngKey = _round(lng);

    final cached = await cache.lookup(latKey, lngKey);
    if (cached != null && _isFresh(cached)) {
      return cached.limitKmh;
    }

    final fetched = await upstream.getSpeedLimitKmh(lat, lng);
    await cache.store(
      latRounded: latKey,
      lngRounded: lngKey,
      limitKmh: fetched,
      source: sourceLabel,
    );
    return fetched;
  }

  bool _isFresh(SpeedLimitCacheRecord r) {
    final age = _now().difference(r.fetchedAt);
    final ttl = r.limitKmh == null ? negativeTtl : positiveTtl;
    return age <= ttl;
  }

  double _round(double v) {
    final f = _pow10(precisionDecimals).toDouble();
    return (v * f).roundToDouble() / f;
  }

  static int _pow10(int n) {
    var r = 1;
    for (var i = 0; i < n; i++) {
      r *= 10;
    }
    return r;
  }
}
