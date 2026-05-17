import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:network_info_plus/network_info_plus.dart';

import '../data/zekra_store.dart';
import '../models/entities.dart';
import 'mapbox_geocoding_service.dart';

/// Wi-Fi SSID first (Android only — iOS gates SSID behind the Hotspot
/// Configuration entitlement), then GPS, then Mapbox reverse-geocode.
class LocationService {
  final ZekraStore store;
  final NetworkInfo _network;
  final MapboxGeocodingService _mapbox;

  LocationService(
    this.store, {
    NetworkInfo? network,
    MapboxGeocodingService? mapbox,
  })  : _network = network ?? NetworkInfo(),
        _mapbox = mapbox ?? MapboxGeocodingService();

  /// Best-effort, never throws. Falls through WiFi SSID → saved Place by GPS
  /// → reverse-geocoded landmark → `'unknown'`.
  Future<String> inferLocation() async {
    try {
      final ssidMatch = await _matchByWifi();
      if (ssidMatch != null) return ssidMatch;

      final position = await _safeGetCurrentPosition();
      if (position != null) {
        final savedMatch = _matchSavedPlace(position);
        if (savedMatch != null) return savedMatch;

        final landmark = await _reverseGeocode(position);
        if (landmark != null) return landmark;
      }
    } catch (e, stack) {
      debugPrint('LocationService: inferLocation failed: $e\n$stack');
    }
    return 'unknown';
  }

  Future<String?> _matchByWifi() async {
    if (!Platform.isAndroid) return null;
    String? ssid;
    try {
      ssid = await _network.getWifiName();
    } catch (e) {
      debugPrint('LocationService: getWifiName failed: $e');
      return null;
    }
    if (ssid == null || ssid.isEmpty) return null;
    final clean = stripWifiQuotes(ssid);
    return store.findPlaceByWifiSsid(clean)?.label;
  }

  Future<Position?> _safeGetCurrentPosition() async {
    final ok = await _ensureLocationPermission();
    if (!ok) return null;
    try {
      return await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 8),
        ),
      );
    } catch (e) {
      debugPrint('LocationService: getCurrentPosition failed: $e');
      return null;
    }
  }

  String? _matchSavedPlace(Position position) {
    PlaceEntity? best;
    double bestDistance = double.infinity;
    for (final place in store.listPlaces()) {
      final d = _haversineMeters(
        position.latitude,
        position.longitude,
        place.latitude,
        place.longitude,
      );
      if (d <= place.radiusMeters && d < bestDistance) {
        best = place;
        bestDistance = d;
      }
    }
    return best?.label;
  }

  Future<String?> _reverseGeocode(Position position) async {
    if (!_mapbox.isConfigured) {
      debugPrint('LocationService: reverseGeocode skipped — Mapbox token not set');
      return null;
    }
    try {
      return await _mapbox.reverseGeocode(
        latitude: position.latitude,
        longitude: position.longitude,
      );
    } catch (e) {
      debugPrint('LocationService: reverseGeocode failed: $e');
      return null;
    }
  }

  Future<bool> _ensureLocationPermission() async {
    final servicesOn = await Geolocator.isLocationServiceEnabled();
    if (!servicesOn) return false;

    var permission = await Geolocator.checkPermission();
    if (permission == LocationPermission.denied) {
      permission = await Geolocator.requestPermission();
    }
    return permission == LocationPermission.always ||
        permission == LocationPermission.whileInUse;
  }

  /// Throws on permission denial — distinct from the chat-time inference
  /// path which silently degrades to `'unknown'`.
  Future<({Position position, String? wifiSsid})> captureCurrent() async {
    final ok = await _ensureLocationPermission();
    if (!ok) {
      throw const LocationCaptureException(
        'Location permission denied or services off.',
      );
    }
    final position = await Geolocator.getCurrentPosition(
      locationSettings: const LocationSettings(
        accuracy: LocationAccuracy.high,
        timeLimit: Duration(seconds: 12),
      ),
    );
    String? ssid;
    if (Platform.isAndroid) {
      try {
        final raw = await _network.getWifiName();
        if (raw != null && raw.isNotEmpty) ssid = stripWifiQuotes(raw);
      } catch (e) {
        debugPrint('LocationService: SSID capture failed: $e');
      }
    }
    return (position: position, wifiSsid: ssid);
  }

  /// Distance to the saved "Home" Place (case-insensitive). Returns null on
  /// any failure path; never throws.
  Future<double?> distanceFromHomeKm() async {
    final home = store
        .listPlaces()
        .where((p) => p.label.trim().toLowerCase().startsWith('home'))
        .firstOrNull;
    if (home == null) return null;

    final ok = await _ensureLocationPermission();
    if (!ok) return null;

    Position position;
    try {
      position = await Geolocator.getCurrentPosition(
        locationSettings: const LocationSettings(
          accuracy: LocationAccuracy.medium,
          timeLimit: Duration(seconds: 8),
        ),
      );
    } catch (e) {
      debugPrint('LocationService: distanceFromHomeKm GPS failed: $e');
      return null;
    }

    final meters = _haversineMeters(
      position.latitude,
      position.longitude,
      home.latitude,
      home.longitude,
    );
    return meters / 1000.0;
  }

  /// `network_info_plus` returns SSIDs wrapped in literal double-quotes on
  /// Android 12+. See https://github.com/fluttercommunity/plus_plugins/issues/2497
  @visibleForTesting
  static String stripWifiQuotes(String s) {
    if (s.length >= 2 && s.startsWith('"') && s.endsWith('"')) {
      return s.substring(1, s.length - 1);
    }
    return s;
  }

  static double _haversineMeters(
    double lat1,
    double lon1,
    double lat2,
    double lon2,
  ) {
    const earthRadiusMeters = 6371000.0;
    final dLat = _toRadians(lat2 - lat1);
    final dLon = _toRadians(lon2 - lon1);
    final a = math.pow(math.sin(dLat / 2), 2) +
        math.cos(_toRadians(lat1)) *
            math.cos(_toRadians(lat2)) *
            math.pow(math.sin(dLon / 2), 2);
    final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
    return earthRadiusMeters * c;
  }

  static double _toRadians(double degrees) => degrees * math.pi / 180.0;
}

class LocationCaptureException implements Exception {
  final String message;
  const LocationCaptureException(this.message);

  @override
  String toString() => 'LocationCaptureException: $message';
}
