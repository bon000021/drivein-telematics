// Overpass-backed implementation of [SpeedLimitProvider].
//
// Queries the public Overpass endpoint for `highway` ways within ~25m of
// the GPS point, picks the best candidate, and extracts the `maxspeed`
// tag. Falls back to a per-road-class default (Indian MoRTH limits by
// default) when the tag is missing. Returns `null` on any other failure
// so the scoring layer can decide what to do.
//
// ⚠️ The public Overpass endpoint is rate-limited and explicitly not for
//    production traffic. Fine for dev/beta; self-host or move to a paid
//    mirror before scaling.
// ⚠️ Do NOT call this from the hot path of sensor processing. It must
//    always sit behind [CachedSpeedLimitProvider].

import 'dart:async';
import 'dart:convert';
import 'dart:developer' as developer;

import 'package:http/http.dart' as http;

import '../../config/api_config.dart';
import 'speed_limit_provider.dart';

class OsmSpeedLimitProvider implements SpeedLimitProvider {
  final http.Client _client;
  final String endpoint;
  final String userAgent;
  final Duration timeout;
  final double radiusMeters;

  /// Road-class → default speed limit (km/h), applied only when the matched
  /// way has a `highway` tag we recognise but no parseable `maxspeed`. The
  /// canonical values live in `ScoringConfig`; the provider takes them by
  /// value so it stays decoupled from scoring.
  final Map<String, int> fallbackByHighwayClass;

  OsmSpeedLimitProvider({
    http.Client? client,
    this.endpoint = ApiConfig.overpassEndpoint,
    this.userAgent = ApiConfig.userAgent,
    this.timeout = ApiConfig.overpassTimeout,
    this.radiusMeters = 25,
    this.fallbackByHighwayClass = const {},
  }) : _client = client ?? http.Client();

  @override
  Future<int?> getSpeedLimitKmh(double lat, double lng) async {
    final query = '[out:json][timeout:2];'
        '(way(around:$radiusMeters,$lat,$lng)[highway];);'
        'out tags;';

    http.Response res;
    try {
      res = await _client
          .post(
            Uri.parse(endpoint),
            headers: {'User-Agent': userAgent},
            body: {'data': query},
          )
          .timeout(timeout);
    } on TimeoutException {
      return null;
    } catch (_) {
      return null;
    }
    if (res.statusCode != 200) return null;

    Map<String, dynamic> body;
    try {
      body = jsonDecode(res.body) as Map<String, dynamic>;
    } catch (_) {
      return null;
    }

    final elements =
        (body['elements'] as List?)?.cast<Map<String, dynamic>>() ?? const [];
    final best = _pickBestWay(elements);
    if (best == null) return null;

    final tags = (best['tags'] as Map?)?.cast<String, dynamic>() ?? const {};
    final rawMaxspeed = tags['maxspeed'] as String?;
    if (rawMaxspeed != null) {
      final parsed = parseMaxspeed(rawMaxspeed);
      if (parsed != null) return parsed;
    }

    final highway = tags['highway'] as String?;
    if (highway != null) {
      final fallback = fallbackByHighwayClass[highway];
      if (fallback != null) {
        developer.log(
          'speed-limit fallback: highway=$highway → $fallback km/h '
          '(no parseable maxspeed on way ${best['id']})',
          name: 'OsmSpeedLimitProvider',
        );
        return fallback;
      }
    }
    return null;
  }

  /// Pick the best way from the Overpass result. Overpass doesn't order by
  /// distance, so we score: a parseable `maxspeed` beats no tag, and a
  /// higher road class beats a lower one. Ties broken by first-seen.
  Map<String, dynamic>? _pickBestWay(List<Map<String, dynamic>> elements) {
    Map<String, dynamic>? best;
    int bestScore = -1;
    for (final el in elements) {
      if (el['type'] != 'way') continue;
      final tags = (el['tags'] as Map?)?.cast<String, dynamic>() ?? const {};
      final highway = tags['highway'] as String?;
      if (highway == null) continue;
      final hasMaxspeed =
          tags['maxspeed'] is String && parseMaxspeed(tags['maxspeed']) != null;
      final score = (hasMaxspeed ? 100 : 0) + _roadClassPriority(highway);
      if (score > bestScore) {
        bestScore = score;
        best = el;
      }
    }
    return best;
  }

  static int _roadClassPriority(String highway) {
    switch (highway) {
      case 'motorway':
        return 10;
      case 'trunk':
        return 9;
      case 'primary':
        return 8;
      case 'secondary':
        return 7;
      case 'tertiary':
        return 6;
      case 'unclassified':
        return 5;
      case 'residential':
        return 4;
      case 'living_street':
        return 3;
      case 'service':
        return 2;
      default:
        return 1;
    }
  }

  /// Parse an OSM `maxspeed` tag. Returns km/h, or `null` if the value is
  /// a zone reference (`IN:urban`, `DE:rural`), a non-numeric token
  /// (`signals`, `variable`, `none`), or otherwise unparseable.
  ///
  /// Visible for testing.
  static int? parseMaxspeed(String raw) {
    final t = raw.trim().toLowerCase();
    if (t.isEmpty) return null;
    if (t.contains(':')) return null;
    if (t == 'signals' || t == 'variable' || t == 'none' || t == 'walk') {
      return null;
    }

    final mph = RegExp(r'^(\d+(?:\.\d+)?)\s*mph$').firstMatch(t);
    if (mph != null) {
      final v = double.parse(mph.group(1)!);
      return (v * 1.60934).round();
    }
    final knots = RegExp(r'^(\d+(?:\.\d+)?)\s*knots?$').firstMatch(t);
    if (knots != null) {
      final v = double.parse(knots.group(1)!);
      return (v * 1.852).round();
    }
    final kph =
        RegExp(r'^(\d+(?:\.\d+)?)\s*(?:kph|km/h|kmh)?$').firstMatch(t);
    if (kph != null) {
      return double.parse(kph.group(1)!).round();
    }
    return null;
  }

  void close() => _client.close();
}
