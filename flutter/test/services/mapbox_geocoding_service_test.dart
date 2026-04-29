import 'package:flutter_test/flutter_test.dart';
import 'package:zekra/services/mapbox_geocoding_service.dart';

void main() {
  group('MapboxGeocodingService.parseForwardResponse', () {
    test('parses a typical v6 forward response into suggestions', () {
      const body = '''
{
  "type": "FeatureCollection",
  "features": [
    {
      "type": "Feature",
      "geometry": {"type": "Point", "coordinates": [35.5018, 33.8938]},
      "properties": {
        "name": "Hamra Street",
        "full_address": "Hamra Street, Beirut, Lebanon",
        "place_formatted": "Beirut, Lebanon"
      }
    },
    {
      "type": "Feature",
      "geometry": {"type": "Point", "coordinates": [35.4955, 33.8869]},
      "properties": {
        "name": "AUB Medical Center",
        "full_address": "Cairo Street, Beirut, Lebanon"
      }
    }
  ]
}
''';
      final results = MapboxGeocodingService.parseForwardResponse(body);
      expect(results, hasLength(2));
      expect(results[0].name, 'Hamra Street');
      expect(results[0].fullAddress, 'Hamra Street, Beirut, Lebanon');
      expect(results[0].latitude, closeTo(33.8938, 1e-6));
      expect(results[0].longitude, closeTo(35.5018, 1e-6));
      expect(results[1].name, 'AUB Medical Center');
    });

    test('falls back to place_formatted when full_address is missing', () {
      const body = '''
{
  "features": [
    {
      "geometry": {"type": "Point", "coordinates": [-73.9857, 40.7484]},
      "properties": {
        "name": "Empire State Building",
        "place_formatted": "New York, NY"
      }
    }
  ]
}
''';
      final results = MapboxGeocodingService.parseForwardResponse(body);
      expect(results, hasLength(1));
      expect(results.single.fullAddress, 'New York, NY');
    });

    test('skips features missing coordinates', () {
      const body = '''
{
  "features": [
    {
      "geometry": null,
      "properties": {"name": "Bad", "full_address": "No coords"}
    },
    {
      "geometry": {"type": "Point", "coordinates": [35.0, 33.0]},
      "properties": {"name": "Good", "full_address": "Has coords"}
    }
  ]
}
''';
      final results = MapboxGeocodingService.parseForwardResponse(body);
      expect(results, hasLength(1));
      expect(results.single.name, 'Good');
    });

    test('returns empty list when features array is missing or empty', () {
      expect(
        MapboxGeocodingService.parseForwardResponse('{"features": []}'),
        isEmpty,
      );
      expect(
        MapboxGeocodingService.parseForwardResponse('{}'),
        isEmpty,
      );
    });

    test('skips features with neither name nor address', () {
      const body = '''
{
  "features": [
    {
      "geometry": {"type": "Point", "coordinates": [35.0, 33.0]},
      "properties": {}
    }
  ]
}
''';
      expect(
        MapboxGeocodingService.parseForwardResponse(body),
        isEmpty,
      );
    });
  });

  group('MapboxSuggestion equality', () {
    test('two suggestions with the same fields are equal', () {
      const a = MapboxSuggestion(
        name: 'X',
        fullAddress: 'X, Y',
        latitude: 1.0,
        longitude: 2.0,
      );
      const b = MapboxSuggestion(
        name: 'X',
        fullAddress: 'X, Y',
        latitude: 1.0,
        longitude: 2.0,
      );
      expect(a, equals(b));
      expect(a.hashCode, equals(b.hashCode));
    });
  });
}
