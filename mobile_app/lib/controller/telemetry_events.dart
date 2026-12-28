import '../network/telemetry_link.dart';

enum HapticEffect {
  button,
  gear,
  engineStart,
  engineStop,
  collision,
  hardBrake,
  roughRoad,
  rpm,
  connectionLost,
}

typedef HapticEvent = ({HapticEffect effect, double strength});

class TelemetryEvents {
  TelemetryFrame? _previous;
  double? _stamp;
  bool _braking = false, _rough = false, _revving = false;

  void reset() {
    _previous = null;
    _stamp = null;
    _braking = _rough = _revving = false;
  }

  bool get hasGear => _gear(_previous) != null;
  double? _gear(TelemetryFrame? frame) =>
      frame?.number('displayed_gear') ?? frame?.number('gear');

  void observe(
    TelemetryFrame frame,
    double nowMs,
    void Function(HapticEvent) emit,
  ) {
    if (frame.status != TelemetryStatus.live) {
      reset();
      return;
    }
    final stamp = frame.number('sample_ms') ?? nowMs;
    final previous = _previous;
    final dt = _stamp == null ? 0.0 : (stamp - _stamp!) / 1000;
    if (previous != null && dt == 0) return;
    if (dt < 0 || dt > .55) reset();
    final before = _previous;
    _previous = frame;
    _stamp = stamp;
    if (before == null) {
      _revving = (frame.number('rpm') ?? 0) >= 1900;
      return;
    }
    void event(HapticEffect effect, [double strength = 1]) =>
        emit((effect: effect, strength: strength));
    final gear = _gear(frame);
    if (gear != null && _gear(before) != null && gear != _gear(before)) {
      event(HapticEffect.gear);
    }
    final engine = frame.flag('engine_on');
    if (engine != null &&
        before.flag('engine_on') != null &&
        engine != before.flag('engine_on')) {
      event(engine ? HapticEffect.engineStart : HapticEffect.engineStop);
    }
    double damageChange(String field) {
      final old = before.number(field), next = frame.number(field);
      return old != null && next != null ? next - old : 0;
    }

    final body = damageChange('body_wear');
    final trailer = damageChange('trailer_wear');
    final impact = body > trailer ? body : trailer;
    if (impact >= .01) {
      event(HapticEffect.collision, (.45 + impact * 5).clamp(.45, 1.0));
    }

    final priorSpeed = before.number('speed_mps')?.abs();
    final speed = frame.number('speed_mps')?.abs();
    final brake = frame.number('effective_brake');
    final decel = priorSpeed != null && speed != null && dt >= .04
        ? (priorSpeed - speed) / dt
        : 0;
    if (!_braking &&
        brake != null &&
        brake >= .72 &&
        decel >= 3.8 &&
        (priorSpeed ?? 0) >= 5) {
      _braking = true;
      event(HapticEffect.hardBrake);
    } else if (brake == null || brake < .5 || decel < 2) {
      _braking = false;
    }
    final vertical = frame.number('vertical_accel_mps2');
    final priorVertical = before.number('vertical_accel_mps2');
    final bump = vertical != null && priorVertical != null
        ? (vertical - priorVertical).abs()
        : 0;
    if (!_rough && bump >= 3 && (speed ?? 0) > 4) {
      _rough = true;
      event(HapticEffect.roughRoad);
    } else if (bump < 1.2) {
      _rough = false;
    }
    final rpm = frame.number('rpm');
    if (engine == true && rpm != null && rpm >= 1900 && !_revving) {
      _revving = true;
      event(HapticEffect.rpm);
    } else if (engine != true || rpm == null || rpm < 1700) {
      _revving = false;
    }
  }
}
