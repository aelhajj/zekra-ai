import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

/// Mapbox **Search Box** for the caregiver "Add by address" flow.
///
/// We use the Search Box API (`/search/searchbox/v1/suggest` →
/// `/search/searchbox/v1/retrieve`) rather than Geocoding v6 because v6 is
/// address-only — it does not return POIs / businesses / venues, so queries
/// like "Centre Bell" or "Dr. Samir clinic" come back useless. Search Box
/// covers addresses, POIs, and landmarks, on the same free tier (100k
/// requests/month, single token, no billing required), and is purpose-built
/// for typing-as-you-go autocomplete.
///
/// Two-step flow per Mapbox's billing model:
/// 1. `/suggest` returns lightweight rows ([MapboxSuggestion]) with a
///    `mapbox_id` but no coordinates. Multiple keystrokes count as one
///    billable session as long as they share the same `session_token`.
/// 2. `/retrieve` exchanges a `mapbox_id` for the resolved
///    [MapboxResolvedPlace] (with coordinates). The retrieve call is what
///    closes the billable session — afterward we rotate the session token via
///    [newSession] so the next typing run starts a fresh session.
///
/// Token is supplied at build time via
/// `--dart-define=MAPBOX_PUBLIC_TOKEN=pk.eyJ1...`. When empty, [suggest]
/// throws [MapboxConfigException] so the UI can show a clear "set the token"
/// message instead of an opaque 401.
class MapboxGeocodingService {
  static const String _publicToken = String.fromEnvironment(
    'MAPBOX_PUBLIC_TOKEN',
  );

  static const String _suggestEndpoint =
      'https://api.mapbox.com/search/searchbox/v1/suggest';
  static const String _retrieveEndpoint =
      'https://api.mapbox.com/search/searchbox/v1/retrieve';
  static const String _reverseEndpoint =
      'https://api.mapbox.com/search/searchbox/v1/reverse';
  static const String _staticEndpoint =
      'https://api.mapbox.com/styles/v1/mapbox/streets-v12/static';

  /// Default Search Box result types — addresses + POIs + named places. Drops
  /// `country` and `region` (too coarse to ever save as a Place).
  static const String _defaultTypes = 'address,poi,place,locality,neighborhood,street';

  final http.Client _client;
  final Uuid _uuid;
  String _sessionToken;

  MapboxGeocodingService({http.Client? client, Uuid? uuid})
      : _client = client ?? http.Client(),
        _uuid = uuid ?? const Uuid(),
        _sessionToken = (uuid ?? const Uuid()).v4();

  bool get isConfigured => _publicToken.isNotEmpty;

  /// Rotate the Search Box session token. Call after a successful
  /// [retrieve] + save so the next caregiver search starts fresh and
  /// Mapbox bills it as a new session. No-op otherwise.
  void newSession() {
    _sessionToken = _uuid.v4();
  }

  /// Forward-search [query] and return up to [limit] suggestions, ordered by
  /// Mapbox relevance. Returns an empty list for whitespace-only queries.
  ///
  /// [proximity] biases results toward a (lon, lat) point — pass the
  /// caregiver's current GPS so a clinic near them ranks above the same
  /// name on another continent.
  ///
  /// [country] is an ISO 3166-1 alpha-2 code (e.g. `'ca'`, `'lb'`). When
  /// provided, results are restricted to that country. Strongly recommended
  /// for POI search — without it "Centre Bell" can return matches on the
  /// wrong continent.
  Future<List<MapboxSuggestion>> suggest(
    String query, {
    int limit = 5,
    ({double longitude, double latitude})? proximity,
    String? country,
    String types = _defaultTypes,
  }) async {
    if (!isConfigured) {
      throw const MapboxConfigException(
        'MAPBOX_PUBLIC_TOKEN not set. Pass it via --dart-define when '
        'building (see scripts/deploy_pixel.sh).',
      );
    }
    final trimmed = query.trim();
    if (trimmed.isEmpty) return const [];

    final params = <String, String>{
      'q': trimmed,
      'access_token': _publicToken,
      'session_token': _sessionToken,
      'limit': '$limit',
      'types': types,
    };
    if (proximity != null) {
      params['proximity'] = '${proximity.longitude},${proximity.latitude}';
    }
    if (country != null && country.isNotEmpty) {
      params['country'] = country.toLowerCase();
    }
    final uri = Uri.parse(_suggestEndpoint).replace(queryParameters: params);

    final http.Response response;
    try {
      response = await _client.get(uri).timeout(const Duration(seconds: 8));
    } catch (e) {
      debugPrint('MapboxGeocodingService: suggest failed: $e');
      throw MapboxRequestException('Could not reach Mapbox: $e');
    }
    if (response.statusCode != 200) {
      throw MapboxRequestException(
        'Mapbox returned ${response.statusCode}: ${response.body}',
      );
    }
    return parseSuggestResponse(response.body);
  }

  /// Resolve a [MapboxSuggestion.mapboxId] to a full [MapboxResolvedPlace]
  /// with coordinates. Mapbox bills this as the "session-closing" call —
  /// caller should call [newSession] after persisting the place so the next
  /// search starts a fresh billable session.
  Future<MapboxResolvedPlace> retrieve(String mapboxId) async {
    if (!isConfigured) {
      throw const MapboxConfigException('MAPBOX_PUBLIC_TOKEN not set.');
    }
    if (mapboxId.isEmpty) {
      throw MapboxRequestException('retrieve called with empty mapbox_id');
    }
    final uri = Uri.parse('$_retrieveEndpoint/$mapboxId').replace(
      queryParameters: {
        'access_token': _publicToken,
        'session_token': _sessionToken,
      },
    );
    final http.Response response;
    try {
      response = await _client.get(uri).timeout(const Duration(seconds: 8));
    } catch (e) {
      debugPrint('MapboxGeocodingService: retrieve failed: $e');
      throw MapboxRequestException('Could not reach Mapbox: $e');
    }
    if (response.statusCode != 200) {
      throw MapboxRequestException(
        'Mapbox returned ${response.statusCode}: ${response.body}',
      );
    }
    final resolved = parseRetrieveResponse(response.body);
    if (resolved == null) {
      throw MapboxRequestException(
        'Mapbox /retrieve response had no usable feature.',
      );
    }
    return resolved;
  }

  /// Reverse-geocode (longitude, latitude) to the nearest named POI or
  /// street. Used by `where_am_i` to give the patient context when their
  /// current location isn't a saved [PlaceEntity] — e.g. "you're at
  /// Starbucks". Returns null when nothing usable comes back; never throws
  /// (failures degrade silently so the chat stays alive).
  ///
  /// Lightweight: a single GET, no session token (reverse isn't billed as
  /// part of a typing session).
  Future<String?> reverseGeocode({
    required double latitude,
    required double longitude,
  }) async {
    if (!isConfigured) return null;
    final uri = Uri.parse(_reverseEndpoint).replace(queryParameters: {
      'longitude': longitude.toString(),
      'latitude': latitude.toString(),
      'access_token': _publicToken,
      'limit': '1',
      'types': 'poi,address,street,place,neighborhood',
    });
    final http.Response response;
    try {
      response = await _client.get(uri).timeout(const Duration(seconds: 6));
    } catch (e) {
      debugPrint('MapboxGeocodingService: reverse failed: $e');
      return null;
    }
    if (response.statusCode != 200) {
      debugPrint('MapboxGeocodingService: reverse ${response.statusCode}');
      return null;
    }
    return parseReverseResponse(response.body);
  }

  /// Decode a Search Box `/reverse` response body into a short label.
  ///
  /// **Only returns a label when the feature is a POI** — a named landmark
  /// the patient might actually recognize (café, park, hospital, library).
  /// Returns null for plain addresses / streets, so the caller can render
  /// a soothing "somewhere new, close to home" message instead of dropping
  /// a raw "1630 Avenue Lincoln" on a confused patient. Verified 2026-05-13:
  /// showing the street address on the patient home read as stressful and
  /// arbitrary because the patient doesn't know that street is where they
  /// actually are.
  ///
  /// Public so unit tests can exercise the parser without a live HTTP call.
  @visibleForTesting
  static String? parseReverseResponse(String body) {
    final decoded = jsonDecode(body) as Map<String, dynamic>;
    final features = decoded['features'] as List<dynamic>? ?? const [];
    for (final raw in features) {
      final feature = raw as Map<String, dynamic>;
      final properties = feature['properties'] as Map<String, dynamic>? ?? {};
      final featureType =
          (properties['feature_type'] as String?)?.toLowerCase().trim() ?? '';
      // Only surface POIs — named places the patient can orient against.
      // Skip street, address, place (city), neighborhood, etc.
      if (featureType != 'poi') continue;
      final name = (properties['name'] as String?)?.trim();
      if (name != null && name.isNotEmpty) return name;
    }
    return null;
  }

  /// URL of a 2x-density street-style thumbnail centred on (lat, lng) with a
  /// red pin overlay. Caller drops it into `Image.network` — no auth header
  /// needed since the token is in the query string.
  String staticMapImageUrl({
    required double latitude,
    required double longitude,
    int width = 400,
    int height = 200,
    int zoom = 15,
  }) {
    if (!isConfigured) {
      throw const MapboxConfigException('MAPBOX_PUBLIC_TOKEN not set.');
    }
    // Note: Mapbox URL ordering is `lon,lat` for both the pin and the centre.
    final pin = 'pin-l+e25555($longitude,$latitude)';
    final centre = '$longitude,$latitude,$zoom';
    final size = '${width}x$height@2x';
    return '$_staticEndpoint/$pin/$centre/$size'
        '?access_token=$_publicToken';
  }

  /// Platform-appropriate URI for opening (lat, lng) labelled [label] in the
  /// device's default maps app. iOS → Apple Maps, Android → Google Maps.
  static Uri mapAppUri({
    required double latitude,
    required double longitude,
    required String label,
  }) {
    final encodedLabel = Uri.encodeComponent(label);
    if (Platform.isIOS) {
      return Uri.parse(
        'https://maps.apple.com/?q=$encodedLabel&ll=$latitude,$longitude',
      );
    }
    // geo: with q= label drops a pin in Google Maps on Android. Falls back to
    // the Maps web URL on devices without a registered geo: handler.
    return Uri.parse(
      'geo:$latitude,$longitude?q=$latitude,$longitude($encodedLabel)',
    );
  }

  /// Decode a Search Box `/suggest` response body into a list of
  /// lightweight [MapboxSuggestion]s (no coordinates). Public so unit tests
  /// can exercise the parser without a live HTTP call.
  @visibleForTesting
  static List<MapboxSuggestion> parseSuggestResponse(String body) {
    final decoded = jsonDecode(body) as Map<String, dynamic>;
    final raw = decoded['suggestions'] as List<dynamic>? ?? const [];
    final results = <MapboxSuggestion>[];
    for (final entry in raw) {
      final s = entry as Map<String, dynamic>;
      final name = (s['name'] as String?) ?? '';
      final mapboxId = (s['mapbox_id'] as String?) ?? '';
      if (name.isEmpty || mapboxId.isEmpty) continue;
      final fullAddress = (s['full_address'] as String?) ??
          (s['place_formatted'] as String?) ??
          (s['address'] as String?) ??
          name;
      results.add(MapboxSuggestion(
        name: name,
        fullAddress: fullAddress,
        mapboxId: mapboxId,
        featureType: (s['feature_type'] as String?) ?? '',
      ));
    }
    return results;
  }

  /// Decode a Search Box `/retrieve` response body. Returns the first usable
  /// feature, or null if the response had no features with coordinates.
  /// Public so unit tests can exercise the parser without a live HTTP call.
  @visibleForTesting
  static MapboxResolvedPlace? parseRetrieveResponse(String body) {
    final decoded = jsonDecode(body) as Map<String, dynamic>;
    final features = decoded['features'] as List<dynamic>? ?? const [];
    for (final raw in features) {
      final feature = raw as Map<String, dynamic>;
      final geometry = feature['geometry'] as Map<String, dynamic>?;
      final coords = geometry?['coordinates'] as List<dynamic>?;
      if (coords == null || coords.length < 2) continue;
      final longitude = (coords[0] as num).toDouble();
      final latitude = (coords[1] as num).toDouble();
      final properties = feature['properties'] as Map<String, dynamic>? ?? {};
      final name = (properties['name'] as String?) ?? '';
      final fullAddress = (properties['full_address'] as String?) ??
          (properties['place_formatted'] as String?) ??
          name;
      if (name.isEmpty && fullAddress.isEmpty) continue;
      return MapboxResolvedPlace(
        name: name.isNotEmpty ? name : fullAddress,
        fullAddress: fullAddress,
        latitude: latitude,
        longitude: longitude,
      );
    }
    return null;
  }

  void close() => _client.close();
}

/// One row in the autocomplete dropdown — lightweight (no coordinates yet).
/// Tap → [MapboxGeocodingService.retrieve] to get a [MapboxResolvedPlace].
@immutable
class MapboxSuggestion {
  final String name;
  final String fullAddress;
  final String mapboxId;

  /// `'address'`, `'poi'`, `'place'`, etc. — used to pick a leading icon.
  final String featureType;

  const MapboxSuggestion({
    required this.name,
    required this.fullAddress,
    required this.mapboxId,
    this.featureType = '',
  });

  @override
  bool operator ==(Object other) =>
      other is MapboxSuggestion &&
      other.name == name &&
      other.fullAddress == fullAddress &&
      other.mapboxId == mapboxId &&
      other.featureType == featureType;

  @override
  int get hashCode =>
      Object.hash(name, fullAddress, mapboxId, featureType);
}

/// A resolved place — the result of [MapboxGeocodingService.retrieve], with
/// coordinates ready to drop into a `PlaceEntity`.
@immutable
class MapboxResolvedPlace {
  final String name;
  final String fullAddress;
  final double latitude;
  final double longitude;

  const MapboxResolvedPlace({
    required this.name,
    required this.fullAddress,
    required this.latitude,
    required this.longitude,
  });

  @override
  bool operator ==(Object other) =>
      other is MapboxResolvedPlace &&
      other.name == name &&
      other.fullAddress == fullAddress &&
      other.latitude == latitude &&
      other.longitude == longitude;

  @override
  int get hashCode => Object.hash(name, fullAddress, latitude, longitude);
}

class MapboxConfigException implements Exception {
  final String message;
  const MapboxConfigException(this.message);
  @override
  String toString() => 'MapboxConfigException: $message';
}

class MapboxRequestException implements Exception {
  final String message;
  const MapboxRequestException(this.message);
  @override
  String toString() => 'MapboxRequestException: $message';
}
