import 'dart:io' show Platform;
import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:geolocator/geolocator.dart';
import 'package:network_info_plus/network_info_plus.dart';

import '../data/zekra_store.dart';
import '../models/entities.dart';

/// Resolves the patient's current location to a saved [PlaceEntity] label.
///
/// Strategy: **Wi-Fi first, GPS fallback.** Wi-Fi SSID is the cheapest and
/// most accurate indoor signal — a phone connected to "Sarah-WiFi" is at
/// Sarah's house regardless of GPS noise from concrete walls. iOS gates SSID
/// reads behind a hard-to-obtain entitlement (Hotspot Configuration), so
/// iOS skips the Wi-Fi pass and goes straight to GPS.
///
/// Returns the [PlaceEntity.label] of the matched Place, or `'unknown'` when
/// no signal resolves. The chat tab refreshes this per-send onto
/// `ChatAgent.currentLocation`, which the `where_am_i` tool dispatcher reads.
/// Location intentionally does NOT live in the system prompt — it's dynamic
/// state that the agent fetches via tool call when the patient asks.
class LocationService {
  final ZekraStore store;
  final NetworkInfo _network;

  LocationService(this.store, {NetworkInfo? network})
      : _network = network ?? NetworkInfo();

  /// Best-effort, never-throws location lookup. Failures degrade to
  /// `'unknown'` — the patient gets a working chat even with permissions
  /// denied or location services off.
  Future<String> inferLocation() async {
    try {
      final ssidMatch = await _matchByWifi();
      if (ssidMatch != null) return ssidMatch;

      final gpsMatch = await _matchByGps();
      if (gpsMatch != null) return gpsMatch;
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
    // network_info_plus returns the SSID wrapped in literal double-quotes on
    // Android 12+. Strip them so equality matches the value the caregiver
    // captured at onboarding time (we strip there too).
    final clean = stripWifiQuotes(ssid);
    return store.findPlaceByWifiSsid(clean)?.label;
  }

  Future<String?> _matchByGps() async {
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
      debugPrint('LocationService: getCurrentPosition failed: $e');
      return null;
    }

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

  /// Returns true when we have permission to read location *and* services
  /// are enabled. Caller falls back to `null` location otherwise.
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

  /// Capture the current position + (Android-only) connected SSID for the
  /// caregiver "Mark current location" flow. Throws on permission denial so
  /// the UI can surface a clear message — distinct from the chat-time
  /// inference path which silently degrades to `'unknown'`.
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

  /// Strip the literal double-quotes that `network_info_plus` returns around
  /// SSIDs on Android 12+. Caregiver onboarding strips on capture, so the
  /// chat-time match must strip too or equality fails.
  ///
  /// See https://github.com/fluttercommunity/plus_plugins/issues/2497
  @visibleForTesting
  static String stripWifiQuotes(String s) {
    if (s.length >= 2 && s.startsWith('"') && s.endsWith('"')) {
      return s.substring(1, s.length - 1);
    }
    return s;
  }

  /// Great-circle distance in metres. Earth radius 6371 km.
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
