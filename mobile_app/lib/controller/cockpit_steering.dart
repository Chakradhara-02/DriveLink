import 'dart:math' as math;

import 'controller_frame.dart';

typedef CockpitTuning = ({
  double rotation,
  double deadZone,
  double sensitivity,
  double damping,
  bool gyro,
  bool autoCenter,
  bool brakeInterlock,
  bool cameraPan,
});

const defaultCockpitTuning = (
  rotation: 900.0,
  deadZone: .025,
  sensitivity: 1.0,
  damping: .04,
  gyro: false,
  autoCenter: true,
  brakeInterlock: true,
  cameraPan: true,
);

double wheelLockRadians(double rotation) => rotation * math.pi / 360;

/// SDK uses counterclockwise positive. The painter uses clockwise positive.
double? gameWheelPosition(double? effective, double? raw) {
  for (final value in [effective, raw]) {
    if (value != null && value.isFinite && value.abs() <= 1) return -value;
  }
  return null;
}

/// Sampled by the input transport, independently of widget frames or telemetry.
class CockpitDamping {
  double _output = 0;
  double? _lastSample;

  double sample(double target, double now, double dampingSeconds) {
    target = boundedAxis(target, minimum: -1);
    final dt = (now - (_lastSample ?? now - 1 / 60)).clamp(0.0, .05);
    _lastSample = now;
    final blend = dampingSeconds > 0 ? 1 - math.exp(-dt / dampingSeconds) : 1.0;
    _output += (target - _output) * blend;
    if ((target - _output).abs() < .0001) _output = target;
    return _output;
  }

  void reset() {
    _output = 0;
    _lastSample = null;
  }
}
