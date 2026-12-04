// Thin REST wrapper around the Google Places API (New). Two endpoints used:
// - autocomplete: live suggestions as the user types
// - place details: resolve a placeId to lat/lng + display name
//
// We use a session token for the autocomplete → details handshake so the
// pair is billed as a single session (~$0.017) instead of two separate
// queries (~$0.020). Generate one token per search session and pass it to
// both calls; create a new one for the next search.

import 'dart:convert';
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:google_maps_flutter/google_maps_flutter.dart';
import 'package:http/http.dart' as http;

import '../core/secrets.dart';

class PlaceSuggestion {
  final String placeId;
  final String primaryText;
  final String secondaryText;
  const PlaceSuggestion({
    required this.placeId,
    required this.primaryText,
    required this.secondaryText,
  });
}

class PlaceDetails {
  final String placeId;
  final String displayName;
  final String formattedAddress;
  final LatLng location;
  const PlaceDetails({
    required this.placeId,
    required this.displayName,
    required this.formattedAddress,
    required this.location,
  });
}

class PlacesService {
  static const _autocompleteUrl =
      'https://places.googleapis.com/v1/places:autocomplete';
  static const _detailsBase = 'https://places.googleapis.com/v1/places/';

  /// Returns up to 5 suggestions for [query]. Empty / very short queries
  /// short-circuit to an empty list.
  ///
  /// [origin] biases results toward the user's current location. [sessionToken]
  /// must be reused across all autocomplete calls in a single search session
  /// AND the subsequent [fetchDetails] call so Google bills the pair together.
  Future<List<PlaceSuggestion>> autocomplete({
    required String query,
    required String sessionToken,
    LatLng? origin,
  }) async {
    if (query.trim().length < 2) return const [];
    if (kGoogleMapsRestKey.startsWith('PASTE_KEY_')) {
      debugPrint(
          '[PlacesService] autocomplete skipped — kGoogleMapsRestKey is the '
          'placeholder. Fill in lib/core/secrets.dart.');
      return const [];
    }

    final body = <String, dynamic>{
      'input': query,
      'sessionToken': sessionToken,
      if (origin != null)
        'locationBias': {
          'circle': {
            'center': {
              'latitude': origin.latitude,
              'longitude': origin.longitude,
            },
            'radius': 50000.0, // 50 km
          },
        },
    };

    try {
      final res = await http.post(
        Uri.parse(_autocompleteUrl),
        headers: {
          'Content-Type': 'application/json',
          'X-Goog-Api-Key': kGoogleMapsRestKey,
        },
        body: jsonEncode(body),
      );

      if (res.statusCode != 200) {
        // Most common causes (visible in res.body):
        //   - "Places API (New) has not been used in project ..."  → enable
        //     `Places API (New)` in GCP for the project the key belongs to.
        //   - "API keys with referer restrictions cannot be used ..." → key
        //     restricted to Maps SDK only; allow Places API (New) too.
        //   - 401/403 on a fresh key → billing not enabled on the project.
        debugPrint(
            '[PlacesService] autocomplete HTTP ${res.statusCode}: ${res.body}');
        return const [];
      }

      final json = jsonDecode(res.body) as Map<String, dynamic>;
      final suggestions =
          (json['suggestions'] as List?)?.cast<Map<String, dynamic>>() ??
              const [];

      return suggestions
          .map((s) => s['placePrediction'] as Map<String, dynamic>?)
          .whereType<Map<String, dynamic>>()
          .map((p) {
            final fmt = p['structuredFormat'] as Map<String, dynamic>?;
            return PlaceSuggestion(
              placeId: p['placeId'] as String? ?? '',
              primaryText:
                  (fmt?['mainText'] as Map?)?['text'] as String? ?? '',
              secondaryText:
                  (fmt?['secondaryText'] as Map?)?['text'] as String? ?? '',
            );
          })
          .where((s) => s.placeId.isNotEmpty)
          .take(5)
          .toList();
    } catch (e) {
      debugPrint('[PlacesService] autocomplete error: $e');
      return const [];
    }
  }

  /// Resolves [placeId] to lat/lng + display name. [sessionToken] must match
  /// the one used during autocomplete for session-priced billing.
  Future<PlaceDetails?> fetchDetails({
    required String placeId,
    required String sessionToken,
  }) async {
    if (kGoogleMapsRestKey.startsWith('PASTE_KEY_')) {
      debugPrint(
          '[PlacesService] fetchDetails skipped — kGoogleMapsRestKey is the '
          'placeholder.');
      return null;
    }
    final url = '$_detailsBase$placeId?sessionToken=$sessionToken';
    try {
      final res = await http.get(
        Uri.parse(url),
        headers: {
          'X-Goog-Api-Key': kGoogleMapsRestKey,
          'X-Goog-FieldMask': 'id,displayName,formattedAddress,location',
        },
      );

      if (res.statusCode != 200) {
        debugPrint(
            '[PlacesService] fetchDetails HTTP ${res.statusCode}: ${res.body}');
        return null;
      }

      final json = jsonDecode(res.body) as Map<String, dynamic>;
      final loc = json['location'] as Map<String, dynamic>?;
      if (loc == null) return null;

      return PlaceDetails(
        placeId: json['id'] as String? ?? placeId,
        displayName:
            (json['displayName'] as Map?)?['text'] as String? ?? '',
        formattedAddress: json['formattedAddress'] as String? ?? '',
        location: LatLng(
          (loc['latitude'] as num).toDouble(),
          (loc['longitude'] as num).toDouble(),
        ),
      );
    } catch (e) {
      debugPrint('[PlacesService] fetchDetails error: $e');
      return null;
    }
  }
}

/// Generates a fresh session token (UUIDv4-ish; Google accepts any random
/// string ≤ 36 chars). One token per search session.
String newPlacesSessionToken() {
  final r = math.Random.secure();
  String hex(int n) =>
      List.generate(n, (_) => r.nextInt(16).toRadixString(16)).join();
  return '${hex(8)}-${hex(4)}-${hex(4)}-${hex(4)}-${hex(12)}';
}
