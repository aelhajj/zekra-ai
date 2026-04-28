import 'package:flutter_test/flutter_test.dart';
import 'package:zekra/services/location_service.dart';

void main() {
  group('LocationService.stripWifiQuotes', () {
    test('strips matching surrounding double-quotes (Android 12+ format)', () {
      expect(LocationService.stripWifiQuotes('"Sarah-WiFi"'), 'Sarah-WiFi');
    });

    test('leaves an unquoted SSID alone', () {
      expect(LocationService.stripWifiQuotes('Sarah-WiFi'), 'Sarah-WiFi');
    });

    test('leaves an empty string alone', () {
      expect(LocationService.stripWifiQuotes(''), '');
    });

    test('leaves a single quote alone (one char, not a wrapping pair)', () {
      expect(LocationService.stripWifiQuotes('"'), '"');
    });

    test('leaves a string with only a leading quote alone', () {
      expect(LocationService.stripWifiQuotes('"Sarah-WiFi'), '"Sarah-WiFi');
    });

    test('leaves a string with only a trailing quote alone', () {
      expect(LocationService.stripWifiQuotes('Sarah-WiFi"'), 'Sarah-WiFi"');
    });

    test('strips empty quoted string to empty', () {
      expect(LocationService.stripWifiQuotes('""'), '');
    });

    test('preserves quotes inside the SSID body', () {
      expect(
        LocationService.stripWifiQuotes('"Sarah\'s "home" wifi"'),
        'Sarah\'s "home" wifi',
      );
    });
  });
}
