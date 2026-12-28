import 'dart:async';

/// Uses monotonic deadlines and sends at most one frame after a late wakeup.
/// Old input slots are skipped instead of sending a stale burst.
class InputCadence {
  InputCadence(this._micros, this._send);

  final int Function() _micros;
  final void Function() _send;
  Timer? _timer;
  int _period = 0, _deadline = 0;

  void start(int rate) {
    cancel();
    _period = (1000000 / rate).round();
    _deadline = _micros() + _period;
    _schedule();
  }

  void cancel() {
    _timer?.cancel();
    _timer = null;
  }

  void _schedule() {
    final remaining = _deadline - _micros();
    _timer = Timer(
      Duration(milliseconds: remaining <= 0 ? 0 : (remaining + 999) ~/ 1000),
      _tick,
    );
  }

  void _tick() {
    final now = _micros();
    if (now < _deadline) {
      _schedule();
      return;
    }
    _deadline += ((now - _deadline) ~/ _period + 1) * _period;
    _schedule();
    _send();
  }
}
