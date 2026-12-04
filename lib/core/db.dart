// SQLite persistence layer. Singleton access via `DatabaseHelper.instance`.
// Owns schema creation/migrations and read/write helpers for trips, beta
// sessions, lesson progress, and achievements.
//
// Schema v4 notes:
// - trips gained per-category sub-scores and context fields (see onUpgrade).
// - getStats() uses a distance-weighted mean so short noisy trips don't drag
//   the lifetime average.
// Schema v5 notes:
// - speed_limit_cache table. Lat/lng are pre-rounded by the caller to form
//   the primary key (no provider-specific ids — keeps the cache reusable
//   if we swap providers). `speed_limit_kmh` is nullable: we cache negative
//   lookups too, with a shorter TTL (see CachedSpeedLimitProvider), so we
//   don't hammer Overpass for roads that just lack a `maxspeed` tag.

import 'dart:io';
import 'package:sqflite/sqflite.dart';
import 'package:path/path.dart' as dbpath;

class DatabaseHelper {
  static final DatabaseHelper instance = DatabaseHelper._();
  static Database? _db;
  DatabaseHelper._();

  Future<Database> get database async {
    _db ??= await _initDb();
    return _db!;
  }

  Future<Database> _initDb() async {
    final dir = await getDatabasesPath();
    final path = dbpath.join(dir, 'drivescore.db');
    return openDatabase(
      path,
      version: 8,
      onCreate: (db, _) async {
        await db.execute('''
          CREATE TABLE trips (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            date TEXT NOT NULL,
            score INTEGER NOT NULL,
            seconds INTEGER NOT NULL,
            distance_km REAL NOT NULL,
            max_speed REAL NOT NULL,
            harsh_braking INTEGER NOT NULL,
            harsh_accel INTEGER NOT NULL,
            sharp_turns INTEGER NOT NULL,
            speeding_count INTEGER NOT NULL,
            crash_count INTEGER NOT NULL,
            smoothness_score INTEGER NOT NULL DEFAULT 100,
            speed_score INTEGER NOT NULL DEFAULT 100,
            context_score INTEGER NOT NULL DEFAULT 100,
            consistency_score INTEGER NOT NULL DEFAULT 100,
            trip_hour INTEGER NOT NULL DEFAULT 12,
            contextlabelText TEXT NOT NULL DEFAULT 'Normal',
            speeding_seconds INTEGER NOT NULL DEFAULT 0,
            route_snapshot_path TEXT,
            from_label TEXT,
            to_label TEXT
          )
        ''');
        await db.execute('''
          CREATE TABLE beta_sessions (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            date TEXT NOT NULL,
            name TEXT,
            file_path TEXT NOT NULL,
            score INTEGER NOT NULL,
            seconds INTEGER NOT NULL,
            row_count INTEGER NOT NULL,
            advanced_score INTEGER
          )
        ''');
        await db.execute('''
          CREATE TABLE lesson_progress (
            module_id INTEGER NOT NULL,
            lesson_id INTEGER NOT NULL,
            completed INTEGER NOT NULL DEFAULT 0,
            PRIMARY KEY (module_id, lesson_id)
          )
        ''');
        await db.execute('''
          CREATE TABLE achievements (
            id TEXT PRIMARY KEY,
            unlocked_at TEXT NOT NULL
          )
        ''');
        await db.execute('''
          CREATE TABLE speed_limit_cache (
            lat_rounded REAL NOT NULL,
            lng_rounded REAL NOT NULL,
            speed_limit_kmh INTEGER,
            fetched_at INTEGER NOT NULL,
            source TEXT NOT NULL,
            PRIMARY KEY (lat_rounded, lng_rounded)
          )
        ''');
        await db.execute('''
          CREATE TABLE pending_uploads (
            id INTEGER PRIMARY KEY AUTOINCREMENT,
            trip_id TEXT NOT NULL,
            payload_json TEXT NOT NULL,
            created_at TEXT NOT NULL,
            attempts INTEGER NOT NULL DEFAULT 0,
            last_attempt_at TEXT
          )
        ''');
      },
      onUpgrade: (db, oldVersion, newVersion) async {
        if (oldVersion < 2) {
          await db.execute('''
            CREATE TABLE IF NOT EXISTS beta_sessions (
              id INTEGER PRIMARY KEY AUTOINCREMENT,
              date TEXT NOT NULL,
              name TEXT,
              file_path TEXT NOT NULL,
              score INTEGER NOT NULL,
              seconds INTEGER NOT NULL,
              row_count INTEGER NOT NULL
            )
          ''');
        }
        if (oldVersion < 3) {
          await db.execute('''
            CREATE TABLE IF NOT EXISTS lesson_progress (
              module_id INTEGER NOT NULL,
              lesson_id INTEGER NOT NULL,
              completed INTEGER NOT NULL DEFAULT 0,
              PRIMARY KEY (module_id, lesson_id)
            )
          ''');
          await db.execute('''
            CREATE TABLE IF NOT EXISTS achievements (
              id TEXT PRIMARY KEY,
              unlocked_at TEXT NOT NULL
            )
          ''');
        }
        if (oldVersion < 4) {
          // Add per-category sub-scores and context fields. Each statement
          // is wrapped in try/catch because ALTER TABLE ADD COLUMN throws if
          // the column already exists (e.g. partial upgrade or reinstall).
          for (final sql in [
            "ALTER TABLE trips ADD COLUMN smoothness_score INTEGER NOT NULL DEFAULT 100",
            "ALTER TABLE trips ADD COLUMN speed_score INTEGER NOT NULL DEFAULT 100",
            "ALTER TABLE trips ADD COLUMN context_score INTEGER NOT NULL DEFAULT 100",
            "ALTER TABLE trips ADD COLUMN consistency_score INTEGER NOT NULL DEFAULT 100",
            "ALTER TABLE trips ADD COLUMN trip_hour INTEGER NOT NULL DEFAULT 12",
            "ALTER TABLE trips ADD COLUMN contextlabelText TEXT NOT NULL DEFAULT 'Normal'",
            "ALTER TABLE trips ADD COLUMN speeding_seconds INTEGER NOT NULL DEFAULT 0",
          ]) {
            try { await db.execute(sql); } catch (_) {}
          }
        }
        if (oldVersion < 5) {
          await db.execute('''
            CREATE TABLE IF NOT EXISTS speed_limit_cache (
              lat_rounded REAL NOT NULL,
              lng_rounded REAL NOT NULL,
              speed_limit_kmh INTEGER,
              fetched_at INTEGER NOT NULL,
              source TEXT NOT NULL,
              PRIMARY KEY (lat_rounded, lng_rounded)
            )
          ''');
        }
        if (oldVersion < 6) {
          // Beta-only advanced score column. Nullable: legacy trips and
          // trips recorded with the Advanced Scoring toggle OFF do not
          // have one. ALTER wrapped in try/catch to tolerate partial
          // upgrades / reinstalls (same pattern as v4).
          try {
            await db.execute(
                "ALTER TABLE beta_sessions ADD COLUMN advanced_score INTEGER");
          } catch (_) {}
        }
        if (oldVersion < 7) {
          // Fleet-pipeline upload queue. Holds serialized trip summary
          // JSON until UploadWorker successfully POSTs it to the
          // backend. Survives app restarts and offline windows.
          try {
            await db.execute('''
              CREATE TABLE IF NOT EXISTS pending_uploads (
                id INTEGER PRIMARY KEY AUTOINCREMENT,
                trip_id TEXT NOT NULL,
                payload_json TEXT NOT NULL,
                created_at TEXT NOT NULL,
                attempts INTEGER NOT NULL DEFAULT 0,
                last_attempt_at TEXT
              )
            ''');
          } catch (_) {}
        }
        if (oldVersion < 8) {
          // Trip-history route preview (2026-07-06). The summary screen
          // snapshots its already-rendered route map to a local PNG and
          // reverse-geocodes the endpoints — both were previously
          // display-only and discarded. Persisting them lets the
          // Recent Trips detail sheet show the route + from/to labels
          // with ZERO additional API usage (native map renders are
          // unmetered; the geocode already happened for the summary).
          // Nullable: pre-v8 trips simply have no preview.
          for (final sql in [
            "ALTER TABLE trips ADD COLUMN route_snapshot_path TEXT",
            "ALTER TABLE trips ADD COLUMN from_label TEXT",
            "ALTER TABLE trips ADD COLUMN to_label TEXT",
          ]) {
            try { await db.execute(sql); } catch (_) {}
          }
        }
      },
    );
  }

  /// Returns the inserted row id so callers (TripEngine.stop) can hand
  /// it to the summary screen, which back-fills route_snapshot_path +
  /// from/to labels once its map render + geocode complete.
  Future<int> insertTrip(Map<String, dynamic> trip) async {
    final db = await database;
    return db.insert('trips', trip);
  }

  /// Back-fill display extras onto an existing trip row. Only the
  /// non-null fields are written, so the snapshot and the labels can
  /// arrive independently (map idle vs geocode round-trip).
  Future<void> updateTripExtras(
    int id, {
    String? routeSnapshotPath,
    String? fromLabel,
    String? toLabel,
  }) async {
    final values = <String, dynamic>{
      'route_snapshot_path': ?routeSnapshotPath,
      'from_label': ?fromLabel,
      'to_label': ?toLabel,
    };
    if (values.isEmpty) return;
    final db = await database;
    await db.update('trips', values, where: 'id = ?', whereArgs: [id]);
  }

  Future<List<Map<String, dynamic>>> getTrips({int limit = 50}) async {
    final db = await database;
    return db.query('trips', orderBy: 'id DESC', limit: limit);
  }

  Future<Map<String, dynamic>> getStats() async {
    final db = await database;
    final rows = await db.query('trips');
    if (rows.isEmpty) { return {}; }
    final count = rows.length;
    // Distance-weighted average — longer trips have more data so they should
    // weigh more heavily. Short noisy trips (~1 km grocery runs) no longer
    // drag the displayed average around. Falls back to unweighted mean if
    // total distance is 0 (e.g. GPS never produced a fix).
    final scoreDistSum = rows
        .map((r) => (r['score'] as int) * (r['distance_km'] as double))
        .fold<double>(0.0, (a, b) => a + b);
    final totalDist = rows
        .map((r) => r['distance_km'] as double)
        .reduce((a, b) => a + b);
    final avgScore = totalDist > 0.01
        ? scoreDistSum / totalDist
        : rows.map((r) => r['score'] as int).reduce((a, b) => a + b) / count;
    final bestScore = rows
        .map((r) => r['score'] as int)
        .reduce((a, b) => a > b ? a : b);
    final totalSecs =
        rows.map((r) => r['seconds'] as int).reduce((a, b) => a + b);
    final incidents = rows
        .map((r) =>
            (r['harsh_braking'] as int) +
            (r['harsh_accel'] as int) +
            (r['sharp_turns'] as int))
        .reduce((a, b) => a + b);
    return {
      'count': count,
      'avgScore': avgScore.round(),
      'bestScore': bestScore,
      'totalDistKm': totalDist,
      'totalSecs': totalSecs,
      'incidents': incidents,
    };
  }

  // ── Beta sessions ──────────────────────────────────────────────────────────

  Future<int> insertBetaSession(Map<String, dynamic> session) async {
    final db = await database;
    return db.insert('beta_sessions', session);
  }

  Future<void> updateBetaSessionName(int id, String name) async {
    final db = await database;
    await db.update('beta_sessions', {'name': name},
        where: 'id = ?', whereArgs: [id]);
  }

  Future<void> deleteBetaSession(int id) async {
    final db = await database;
    await db.delete('beta_sessions', where: 'id = ?', whereArgs: [id]);
  }

  Future<List<Map<String, dynamic>>> getBetaSessions() async {
    final db = await database;
    return db.query('beta_sessions', orderBy: 'id DESC');
  }

  // Wipes trips, beta sessions (and their CSV files), achievements and
  // lesson progress. Used by the Beta Testing reset action.
  Future<void> resetAllData() async {
    final db = await database;
    final sessions = await db.query('beta_sessions');
    for (final s in sessions) {
      final path = s['file_path'] as String?;
      if (path != null) {
        try { await File(path).delete(); } catch (_) {}
      }
    }
    await db.delete('trips');
    await db.delete('beta_sessions');
    await db.delete('achievements');
    await db.delete('lesson_progress');
  }

  // ── Lesson progress ────────────────────────────────────────────────────────

  Future<Set<String>> getLessonCompletions() async {
    final db = await database;
    final rows = await db.query('lesson_progress', where: 'completed = 1');
    return rows.map((r) => '${r['module_id']}_${r['lesson_id']}').toSet();
  }

  Future<void> setLessonCompleted(int moduleId, int lessonId, bool completed) async {
    final db = await database;
    await db.insert(
      'lesson_progress',
      {'module_id': moduleId, 'lesson_id': lessonId, 'completed': completed ? 1 : 0},
      conflictAlgorithm: ConflictAlgorithm.replace,
    );
  }

  // ── Achievements ──────────────────────────────────────────────────────────

  Future<Set<String>> getUnlockedAchievements() async {
    final db = await database;
    final rows = await db.query('achievements');
    return rows.map((r) => r['id'] as String).toSet();
  }

  Future<void> unlockAchievement(String id) async {
    final db = await database;
    await db.insert(
      'achievements',
      {'id': id, 'unlocked_at': DateTime.now().toIso8601String()},
      conflictAlgorithm: ConflictAlgorithm.ignore,
    );
  }

  // ── Speed-limit cache ─────────────────────────────────────────────────────
  // Keyed by rounded lat/lng (provider-agnostic on purpose — caching by
  // placeId/segmentId would leak provider specifics and break when we swap
  // implementations). Wrapped in try/catch: a corrupt or missing cache row
  // must never fail a trip.

  Future<Map<String, dynamic>?> getSpeedLimitCacheRow(
      double latRounded, double lngRounded) async {
    try {
      final db = await database;
      final rows = await db.query(
        'speed_limit_cache',
        where: 'lat_rounded = ? AND lng_rounded = ?',
        whereArgs: [latRounded, lngRounded],
        limit: 1,
      );
      return rows.isEmpty ? null : rows.first;
    } catch (_) {
      return null;
    }
  }

  Future<void> upsertSpeedLimitCacheRow({
    required double latRounded,
    required double lngRounded,
    required int? speedLimitKmh,
    required String source,
  }) async {
    try {
      final db = await database;
      await db.insert(
        'speed_limit_cache',
        {
          'lat_rounded': latRounded,
          'lng_rounded': lngRounded,
          'speed_limit_kmh': speedLimitKmh,
          'fetched_at': DateTime.now().millisecondsSinceEpoch,
          'source': source,
        },
        conflictAlgorithm: ConflictAlgorithm.replace,
      );
    } catch (_) {
      // Swallow — cache writes are best-effort.
    }
  }

  // ── Last trip ─────────────────────────────────────────────────────────────

  Future<Map<String, dynamic>?> getLastTrip() async {
    final db = await database;
    final rows = await db.query('trips', orderBy: 'id DESC', limit: 1);
    return rows.isEmpty ? null : rows.first;
  }

  // ── Pending upload queue (fleet pipeline) ────────────────────────────────
  // Each row is one serialized trip summary waiting to be POSTed to the
  // backend. `attempts` + `last_attempt_at` drive the worker's exponential
  // backoff; on HTTP success the row is deleted. Try/catch wrappers keep
  // upload bookkeeping from ever blocking trip recording.

  Future<int> insertPendingUpload({
    required String tripId,
    required String payloadJson,
  }) async {
    final db = await database;
    return db.insert('pending_uploads', {
      'trip_id': tripId,
      'payload_json': payloadJson,
      'created_at': DateTime.now().toIso8601String(),
      'attempts': 0,
      'last_attempt_at': null,
    });
  }

  Future<List<Map<String, dynamic>>> getPendingUploads({int limit = 100}) async {
    final db = await database;
    return db.query('pending_uploads', orderBy: 'id ASC', limit: limit);
  }

  Future<void> markPendingUploadAttempt(int id, int attempts) async {
    final db = await database;
    await db.update(
      'pending_uploads',
      {
        'attempts': attempts,
        'last_attempt_at': DateTime.now().toIso8601String(),
      },
      where: 'id = ?',
      whereArgs: [id],
    );
  }

  Future<void> deletePendingUpload(int id) async {
    final db = await database;
    await db.delete('pending_uploads', where: 'id = ?', whereArgs: [id]);
  }

  /// Count of trips waiting in the upload queue. Powers the home-screen
  /// upload-health banner ("N trips waiting to upload"). Cheap COUNT(*).
  Future<int> getPendingUploadCount() async {
    final db = await database;
    final rows = await db.rawQuery(
      'SELECT COUNT(*) AS c FROM pending_uploads',
    );
    final c = rows.isNotEmpty ? rows.first['c'] : 0;
    return (c is int) ? c : int.tryParse('$c') ?? 0;
  }
}
