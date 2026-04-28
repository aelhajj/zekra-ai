import 'package:flutter_test/flutter_test.dart';
import 'package:zekra/services/notification_service.dart';

void main() {
  group('notificationIdForUid', () {
    test('is deterministic across calls', () {
      const uid = '11111111-2222-3333-4444-555555555555';
      expect(notificationIdForUid(uid), notificationIdForUid(uid));
    });

    test('produces a positive 31-bit int', () {
      const uid = 'ffffffff-ffff-ffff-ffff-ffffffffffff';
      final id = notificationIdForUid(uid);
      expect(id, greaterThanOrEqualTo(0));
      expect(id, lessThanOrEqualTo(0x7fffffff));
    });

    test('different uids produce different ids', () {
      final a = notificationIdForUid('aaaaaaaa-0000-0000-0000-000000000000');
      final b = notificationIdForUid('bbbbbbbb-0000-0000-0000-000000000000');
      expect(a, isNot(b));
    });

    test('falls back gracefully on a short uid', () {
      final id = notificationIdForUid('short');
      expect(id, greaterThanOrEqualTo(0));
    });
  });
}
