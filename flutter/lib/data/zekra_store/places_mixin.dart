// ignore_for_file: library_private_types_in_public_api
part of '../zekra_store.dart';

mixin PlacesMixin on _ZekraStoreBoxes {
  int putPlace(PlaceEntity place) => placeBox.put(place);

  PlaceEntity? getPlaceByUid(String uid) =>
      placeBox.query(PlaceEntity_.uid.equals(uid)).build().findFirst();

  List<PlaceEntity> listPlaces() => placeBox.getAll();

  PlaceEntity? findPlaceByWifiSsid(String ssid) {
    if (ssid.isEmpty) return null;
    return placeBox.query(PlaceEntity_.wifiSsid.equals(ssid)).build().findFirst();
  }

  /// Closest saved place whose `radiusMeters` covers the coordinates.
  PlaceEntity? findPlaceForCoordinates(double latitude, double longitude) {
    PlaceEntity? best;
    double bestDistance = double.infinity;
    for (final place in placeBox.getAll()) {
      final distance =
          _haversineMeters(latitude, longitude, place.latitude, place.longitude);
      if (distance <= place.radiusMeters && distance < bestDistance) {
        best = place;
        bestDistance = distance;
      }
    }
    return best;
  }

  void deletePlace(String uid) {
    final place = getPlaceByUid(uid);
    if (place != null) placeBox.remove(place.obxId);
  }
}

double _haversineMeters(double lat1, double lon1, double lat2, double lon2) {
  const earthRadiusMeters = 6371000.0;
  double toRadians(double degrees) => degrees * math.pi / 180.0;
  final dLat = toRadians(lat2 - lat1);
  final dLon = toRadians(lon2 - lon1);
  final sinDLat = math.sin(dLat / 2);
  final sinDLon = math.sin(dLon / 2);
  final a = sinDLat * sinDLat +
      math.cos(toRadians(lat1)) * math.cos(toRadians(lat2)) * sinDLon * sinDLon;
  final c = 2 * math.atan2(math.sqrt(a), math.sqrt(1 - a));
  return earthRadiusMeters * c;
}
