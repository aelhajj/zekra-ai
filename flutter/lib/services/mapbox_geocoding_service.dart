import 'dart:convert';
import 'dart:io' show Platform;

import 'package:flutter/foundation.dart';
import 'package:http/http.dart' as http;
import 'package:uuid/uuid.dart';

/// Mapbox Search Box API for address + POI autocomplete.
///
/// Two-step billing model: `/suggest` keystrokes share one `session_token`,
/// then `/retrieve` closes the billable session — caller must invoke
/// [newSession] after persisting so the next typing run starts fresh.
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

  static const String _defaultTypes = 'address,poi,place,locality,neighborhood,street';

  final http.Client _client;
  final Uuid _uuid;
  String _sessionToken;

  factory MapboxGeocodingService({http.Client? client, Uuid? uuid}) {
    final u = uuid ?? const Uuid();
    return MapboxGeocodingService._(client ?? http.Client(), u, u.v4());
  }

  MapboxGeocodingService._(this._client, this._uuid, this._sessionToken);

  bool get isConfigured => _publicToken.isNotEmpty;

  /// Rotate the Search Box session token. Call after a successful [retrieve]
  /// so Mapbox bills the next typing run as a new session.
  void newSession() {
    _sessionToken = _uuid.v4();
  }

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

  /// Mapbox bills this as the session-closing call — caller invokes
  /// [newSession] after persisting so the next search starts fresh.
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

  /// Returns null when nothing usable comes back; never throws so chat
  /// stays alive. No session token — reverse isn't billed as a typing session.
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
    if (response.bodyBytes.length >= 1024 * 1024) {
      debugPrint(
        'MapboxGeocodingService: reverse body ${response.bodyBytes.length}B '
        'exceeds 1 MB cap; dropping',
      );
      return null;
    }
    return parseReverseResponse(response.body);
  }

  /// Only returns a label when the feature is a POI — a named landmark the
  /// patient might recognize. Returns null for plain addresses / streets so
  /// the caller can render a softer fallback instead of a raw street address.
  @visibleForTesting
  static String? parseReverseResponse(String body) {
    final Map<String, dynamic> decoded;
    try {
      decoded = jsonDecode(body) as Map<String, dynamic>;
    } on FormatException catch (e) {
      debugPrint('MapboxGeocodingService: reverse JSON parse failed: $e');
      return null;
    }
    final features = decoded['features'] as List<dynamic>? ?? const [];
    for (final raw in features) {
      final feature = raw as Map<String, dynamic>;
      final properties = feature['properties'] as Map<String, dynamic>? ?? {};
      final featureType =
          (properties['feature_type'] as String?)?.toLowerCase().trim() ?? '';
      if (featureType != 'poi') continue;
      final name = (properties['name'] as String?)?.trim();
      if (name != null && name.isNotEmpty) return name;
    }
    return null;
  }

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
    // Mapbox URL ordering is `lon,lat` for both pin and centre.
    final pin = 'pin-l+e25555($longitude,$latitude)';
    final centre = '$longitude,$latitude,$zoom';
    final size = '${width}x$height@2x';
    return '$_staticEndpoint/$pin/$centre/$size'
        '?access_token=$_publicToken';
  }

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
    return Uri.parse(
      'geo:$latitude,$longitude?q=$latitude,$longitude($encodedLabel)',
    );
  }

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

@immutable
class MapboxSuggestion {
  final String name;
  final String fullAddress;
  final String mapboxId;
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
