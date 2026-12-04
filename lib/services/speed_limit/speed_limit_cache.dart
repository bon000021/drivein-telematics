// Cache interface for speed-limit lookups and its SQLite-backed
// implementation. Kept behind an interface so [CachedSpeedLimitProvider]
// can be unit-tested without hitting SQLite.

import '../../core/db.dart';

class SpeedLimitCacheRecord {
  final int? limitKmh;
  final DateTime fetchedAt;
  final String source;
  const SpeedLimitCacheRecord({
    required this.limitKmh,
    required this.fetchedAt,
    required this.source,
  });
}

abstract class SpeedLimitCache {
  Future<SpeedLimitCacheRecord?> lookup(double latRounded, double lngRounded);
  Future<void> store({
    required double latRounded,
    required double lngRounded,
    required int? limitKmh,
    required String source,
  });
}

class SqliteSpeedLimitCache implements SpeedLimitCache {
  final DatabaseHelper _db;
  SqliteSpeedLimitCache([DatabaseHelper? db]) : _db = db ?? DatabaseHelper.instance;

  @override
  Future<SpeedLimitCacheRecord?> lookup(
      double latRounded, double lngRounded) async {
    final row = await _db.getSpeedLimitCacheRow(latRounded, lngRounded);
    if (row == null) return null;
    try {
      return SpeedLimitCacheRecord(
        limitKmh: row['speed_limit_kmh'] as int?,
        fetchedAt:
            DateTime.fromMillisecondsSinceEpoch(row['fetched_at'] as int),
        source: row['source'] as String,
      );
    } catch (_) {
      // Malformed row — treat as miss so we re-fetch and overwrite.
      return null;
    }
  }

  @override
  Future<void> store({
    required double latRounded,
    required double lngRounded,
    required int? limitKmh,
    required String source,
  }) {
    return _db.upsertSpeedLimitCacheRow(
      latRounded: latRounded,
      lngRounded: lngRounded,
      speedLimitKmh: limitKmh,
      source: source,
    );
  }
}

/// In-memory cache for tests and non-persistent contexts. Takes an
/// optional clock so tests can share the same fake time source as the
/// decorator under test.
class InMemorySpeedLimitCache implements SpeedLimitCache {
  final Map<String, SpeedLimitCacheRecord> _store = {};
  final DateTime Function() _now;

  InMemorySpeedLimitCache({DateTime Function()? now}) : _now = now ?? DateTime.now;

  String _key(double lat, double lng) => '$lat,$lng';

  @override
  Future<SpeedLimitCacheRecord?> lookup(
      double latRounded, double lngRounded) async {
    return _store[_key(latRounded, lngRounded)];
  }

  @override
  Future<void> store({
    required double latRounded,
    required double lngRounded,
    required int? limitKmh,
    required String source,
  }) async {
    _store[_key(latRounded, lngRounded)] = SpeedLimitCacheRecord(
      limitKmh: limitKmh,
      fetchedAt: _now(),
      source: source,
    );
  }

  int get size => _store.length;
  void clear() => _store.clear();
}
