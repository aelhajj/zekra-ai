import 'package:flutter_test/flutter_test.dart';
import 'package:zekra/auth/pin_hash.dart';

void main() {
  group('hashPin', () {
    test('is deterministic for the same pin and salt', () {
      const salt = 'fixed-salt';
      expect(hashPin('1234', salt), hashPin('1234', salt));
    });

    test('produces different hashes for different pins', () {
      const salt = 'fixed-salt';
      expect(hashPin('1234', salt), isNot(hashPin('5678', salt)));
    });

    test('produces different hashes for the same pin with different salts', () {
      expect(hashPin('1234', 'salt-a'), isNot(hashPin('1234', 'salt-b')));
    });
  });

  group('generateSalt', () {
    test('returns a non-empty base64 string', () {
      expect(generateSalt(), isNotEmpty);
    });

    test('produces fresh values across calls', () {
      final salts = {for (var i = 0; i < 10; i++) generateSalt()};
      // 16 random bytes → vanishingly small chance of collision in 10 draws.
      expect(salts.length, 10);
    });
  });
}
