import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;

/// Mapbox forward-geocoding for the caregiver "Add by address" flow.
///
/// One Mapbox account covers everything we need:
///
/// - **Forward Geocoding v6** — autocomplete results as the caregiver types.
///   Free up to 100k requests/month, no billing required.
/// - **Static Images API** — the small map thumbnail under each result so the
///   caregiver can visually confirm the right spot before saving.
/// - The thumbnail is tappable; we hand off to the platform maps app via
///   `url_launcher` so no interactive map SDK is needed for v1.
///
/// Token is supplied at build time via
/// `--dart-define=MAPBOX_PUBLIC_TOKEN=pk.eyJ1...`. When empty, [suggest]
/// throws [MapboxConfigException] so the UI can show a clear "set the token"
/// message instead of an opaque 401.
class MapboxGeocodingService {
  static const String _publicToken = String.fromEnvironment(
    'MAPBOX_PUBLIC_TOKEN',
  );

  static const String _forwardEndpoint =
      'https://api.mapbox.com/search/geocode/v6/forward';
  static const String _staticEndpoint =
      'https://api.mapbox.com/styles/v1/mapbox/streets-v12/static';

  final http.Client _client;

  MapboxGeocodingService({http.Client? client})
      : _client = client ?? http.Client();

  bool get isConfigured => _publicToken.isNotEmpty;

  /// Forward-geocode [query] and return up to [limit] suggestions, ordered by
  /// Mapbox relevance. Returns an empty list for whitespace-only queries.
  ///
  /// [proximity] biases results toward a (lon, lat) point — pass the
  /// caregiver's current GPS so "the clinic" near them ranks above the same
  /// name on another continent.
  Future<List<MapboxSuggestion>> suggest(
    String query, {
    int limit = 5,
    ({double longitude, double latitude})? proximity,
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
      'autocomplete': 'true',
      'limit': '$limit',
    };
    if (proximity != null) {
      params['proximity'] = '${proximity.longitude},${proximity.latitude}';
    }
    final uri = Uri.parse(_forwardEndpoint).replace(queryParameters: params);

    final http.Response response;
    try {
      response = await _client.get(uri).timeout(const Duration(seconds: 8));
    } catch (e) {
      debugPrint('MapboxGeocodingService: request failed: $e');
      throw MapboxRequestException('Could not reach Mapbox: $e');
    }
    if (response.statusCode != 200) {
      throw MapboxRequestException(
        'Mapbox returned ${response.statusCode}: ${response.body}',
      );
    }
    return parseForwardResponse(response.body);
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

  /// Decode a forward-geocoding v6 response body. Public so unit tests can
  /// exercise the parser without a live HTTP call.
  @visibleForTesting
  static List<MapboxSuggestion> parseForwardResponse(String body) {
    final decoded = jsonDecode(body) as Map<String, dynamic>;
    final features = decoded['features'] as List<dynamic>? ?? const [];
    final results = <MapboxSuggestion>[];
    for (final raw in features) {
      final feature = raw as Map<String, dynamic>;
      final properties = feature['properties'] as Map<String, dynamic>? ?? {};
      final geometry = feature['geometry'] as Map<String, dynamic>?;
      final coords = geometry?['coordinates'] as List<dynamic>?;
      if (coords == null || coords.length < 2) continue;
      final longitude = (coords[0] as num).toDouble();
      final latitude = (coords[1] as num).toDouble();

      final name = (properties['name'] as String?) ?? '';
      final fullAddress = (properties['full_address'] as String?) ??
          (properties['place_formatted'] as String?) ??
          name;
      if (name.isEmpty && fullAddress.isEmpty) continue;
      results.add(
        MapboxSuggestion(
          name: name.isNotEmpty ? name : fullAddress,
          fullAddress: fullAddress,
          latitude: latitude,
          longitude: longitude,
        ),
      );
    }
    return results;
  }

  void close() => _client.close();
}

/// One row in the autocomplete dropdown.
@immutable
class MapboxSuggestion {
  final String name;
  final String fullAddress;
  final double latitude;
  final double longitude;

  const MapboxSuggestion({
    required this.name,
    required this.fullAddress,
    required this.latitude,
    required this.longitude,
  });

  @override
  bool operator ==(Object other) =>
      other is MapboxSuggestion &&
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
