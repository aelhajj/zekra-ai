import 'package:flutter_test/flutter_test.dart';
import 'package:zekra/services/mapbox_geocoding_service.dart';

void main() {
  group('MapboxGeocodingService.parseSuggestResponse', () {
    test('parses a typical Search Box /suggest response into suggestions', () {
      const body = '''
{
  "suggestions": [
    {
      "name": "Centre Bell",
      "mapbox_id": "dXJuOm1ieHBvaTpFeGFtcGxlMQ",
      "feature_type": "poi",
      "address": "1909 Avenue des Canadiens-de-Montréal",
      "full_address": "1909 Avenue des Canadiens-de-Montréal, Montréal, QC H4B 5G0, Canada",
      "place_formatted": "Montréal, QC H4B 5G0, Canada"
    },
    {
      "name": "Hamra Street",
      "mapbox_id": "dXJuOm1ieHBvaTpFeGFtcGxlMg",
      "feature_type": "street",
      "full_address": "Hamra Street, Beirut, Lebanon"
    }
  ]
}
''';
      final results = MapboxGeocodingService.parseSuggestResponse(body);
      expect(results, hasLength(2));
      expect(results[0].name, 'Centre Bell');
      expect(results[0].mapboxId, 'dXJuOm1ieHBvaTpFeGFtcGxlMQ');
      expect(results[0].featureType, 'poi');
      expect(results[0].fullAddress,
          '1909 Avenue des Canadiens-de-Montréal, Montréal, QC H4B 5G0, Canada');
      expect(results[1].name, 'Hamra Street');
      expect(results[1].mapboxId, 'dXJuOm1ieHBvaTpFeGFtcGxlMg');
      expect(results[1].featureType, 'street');
    });

    test('falls back to place_formatted when full_address is missing', () {
      const body = '''
{
  "suggestions": [
    {
      "name": "Empire State Building",
      "mapbox_id": "x",
      "feature_type": "poi",
      "place_formatted": "New York, NY"
    }
  ]
}
''';
      final results = MapboxGeocodingService.parseSuggestResponse(body);
      expect(results, hasLength(1));
      expect(results.single.fullAddress, 'New York, NY');
    });

    test('skips suggestions missing name or mapbox_id', () {
      const body = '''
{
  "suggestions": [
    { "name": "No id", "feature_type": "poi" },
    { "mapbox_id": "no_name", "feature_type": "poi" },
    { "name": "Valid", "mapbox_id": "y", "feature_type": "poi", "full_address": "X" }
  ]
}
''';
      final results = MapboxGeocodingService.parseSuggestResponse(body);
      expect(results, hasLength(1));
      expect(results.single.name, 'Valid');
    });

    test('returns empty list when suggestions field is missing', () {
      expect(
        MapboxGeocodingService.parseSuggestResponse('{"attribution":"x"}'),
        isEmpty,
      );
    });
  });

  group('MapboxGeocodingService.parseRetrieveResponse', () {
    test('parses a typical Search Box /retrieve response', () {
      const body = '''
{
  "type": "FeatureCollection",
  "features": [
    {
      "type": "Feature",
      "geometry": { "type": "Point", "coordinates": [-73.5694, 45.4961] },
      "properties": {
        "name": "Centre Bell",
        "full_address": "1909 Avenue des Canadiens-de-Montréal, Montréal, QC H4B 5G0, Canada"
      }
    }
  ]
}
''';
      final resolved = MapboxGeocodingService.parseRetrieveResponse(body);
      expect(resolved, isNotNull);
      expect(resolved!.name, 'Centre Bell');
      expect(resolved.latitude, closeTo(45.4961, 1e-6));
      expect(resolved.longitude, closeTo(-73.5694, 1e-6));
    });

    test('falls back to place_formatted when full_address is missing', () {
      const body = '''
{
  "features": [
    {
      "geometry": { "type": "Point", "coordinates": [-73.9857, 40.7484] },
      "properties": {
        "name": "Empire State Building",
        "place_formatted": "New York, NY"
      }
    }
  ]
}
''';
      final resolved = MapboxGeocodingService.parseRetrieveResponse(body);
      expect(resolved, isNotNull);
      expect(resolved!.fullAddress, 'New York, NY');
    });

    test('returns null when no features have coordinates', () {
      const body = '''
{
  "features": [
    { "type": "Feature", "properties": { "name": "x" } }
  ]
}
''';
      expect(MapboxGeocodingService.parseRetrieveResponse(body), isNull);
    });

    test('returns null on empty feature collection', () {
      expect(
        MapboxGeocodingService.parseRetrieveResponse('{"features":[]}'),
        isNull,
      );
    });
  });
}
