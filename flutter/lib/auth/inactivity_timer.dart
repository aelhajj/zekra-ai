import 'dart:async';

// Restartable single-shot timer. Caregiver shell wraps its body in a Listener
// that calls `bump()` on every pointer event; if the timer expires (5 min by
// default in production, configurable for tests), `onExpire` fires and the
// shell hands back to patient mode.

class InactivityTimer {
  final Duration timeout;
  final void Function() onExpire;
  Timer? _timer;
  bool _disposed = false;

  InactivityTimer({required this.timeout, required this.onExpire});

  void start() {
    bump();
  }

  void bump() {
    if (_disposed) return;
    _timer?.cancel();
    _timer = Timer(timeout, _fire);
  }

  void _fire() {
    if (_disposed) return;
    onExpire();
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
  }

  void dispose() {
    _disposed = true;
    cancel();
  }
}
