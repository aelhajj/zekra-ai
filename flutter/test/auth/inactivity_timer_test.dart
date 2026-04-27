import 'package:fake_async/fake_async.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:zekra/auth/inactivity_timer.dart';

void main() {
  test('fires onExpire after the timeout if never bumped', () {
    fakeAsync((async) {
      var fired = 0;
      final timer = InactivityTimer(
        timeout: const Duration(minutes: 5),
        onExpire: () => fired += 1,
      )..start();

      async.elapse(const Duration(minutes: 4, seconds: 59));
      expect(fired, 0);

      async.elapse(const Duration(seconds: 2));
      expect(fired, 1);

      timer.dispose();
    });
  });

  test('bump() resets the countdown', () {
    fakeAsync((async) {
      var fired = 0;
      final timer = InactivityTimer(
        timeout: const Duration(minutes: 5),
        onExpire: () => fired += 1,
      )..start();

      async.elapse(const Duration(minutes: 4));
      timer.bump();
      async.elapse(const Duration(minutes: 4));
      expect(fired, 0); // would have fired at 5 if not bumped
      async.elapse(const Duration(minutes: 2));
      expect(fired, 1);

      timer.dispose();
    });
  });

  test('cancel() prevents firing', () {
    fakeAsync((async) {
      var fired = 0;
      final timer = InactivityTimer(
        timeout: const Duration(minutes: 5),
        onExpire: () => fired += 1,
      )..start();

      async.elapse(const Duration(minutes: 2));
      timer.cancel();
      async.elapse(const Duration(minutes: 10));
      expect(fired, 0);

      timer.dispose();
    });
  });

  test('dispose() makes the timer permanently inert', () {
    fakeAsync((async) {
      var fired = 0;
      final timer = InactivityTimer(
        timeout: const Duration(seconds: 1),
        onExpire: () => fired += 1,
      )..start();
      timer.dispose();
      timer.bump(); // should be a no-op after dispose
      async.elapse(const Duration(seconds: 5));
      expect(fired, 0);
    });
  });
}
