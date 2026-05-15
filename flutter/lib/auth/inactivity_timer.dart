import 'dart:async';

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
