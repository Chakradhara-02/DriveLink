import 'dart:math' as math;

typedef InputResponse = ({
  double sensitivity,
  double deadZone,
  SteeringCurve curve,
});

const touchResponse = (
  sensitivity: 1.0,
  deadZone: .06,
  curve: SteeringCurve.linear,
);
const pedalResponse = (
  sensitivity: 1.0,
  deadZone: 0.0,
  curve: SteeringCurve.linear,
);

enum SteeringCurve {
  linear('Linear', 1),
  progressive('Progressive', 1.65),
  responsive('Responsive', .65);

  const SteeringCurve(this.label, this.exponent);
  final String label;
  final double exponent;
}

class SteeringSettings {
  const SteeringSettings({
    this.fullLockDegrees = 55,
    this.deadZone = .05,
    this.sensitivity = 1,
    this.smoothingSeconds = .075,
    this.curve = SteeringCurve.progressive,
    this.inverted = false,
  });

  final double fullLockDegrees, deadZone, sensitivity, smoothingSeconds;
  final SteeringCurve curve;
  final bool inverted;

  SteeringSettings copyWith({
    double? fullLockDegrees,
    double? deadZone,
    double? sensitivity,
    double? smoothingSeconds,
    SteeringCurve? curve,
    bool? inverted,
  }) => SteeringSettings(
    fullLockDegrees: fullLockDegrees ?? this.fullLockDegrees,
    deadZone: deadZone ?? this.deadZone,
    sensitivity: sensitivity ?? this.sensitivity,
    smoothingSeconds: smoothingSeconds ?? this.smoothingSeconds,
    curve: curve ?? this.curve,
    inverted: inverted ?? this.inverted,
  );

  double normalize(double relativeDegrees) {
    return shapeSteering(
          relativeDegrees / fullLockDegrees,
          deadZone: deadZone,
          sensitivity: sensitivity,
          curve: curve,
        ) *
        (inverted ? -1 : 1);
  }
}

double shapeSteering(
  double fraction, {
  required double deadZone,
  required SteeringCurve curve,
  double sensitivity = 1,
}) {
  if (!fraction.isFinite || fraction.abs() <= deadZone) return 0;
  final travel = ((fraction.abs() - deadZone) / (1 - deadZone)).clamp(0.0, 1.0);
  final magnitude = applySensitivity(travel, sensitivity);
  return fraction.sign * math.pow(magnitude, curve.exponent).toDouble();
}

// Change the slope around neutral without shifting the full-travel endpoint.
double applySensitivity(double travel, double sensitivity) =>
    sensitivity * travel / (1 + (sensitivity - 1) * travel);

double shortestAngle(double degrees) => (degrees + 180) % 360 - 180;

/// Require a stationary interval and average angles across the ±180° boundary.
class NeutralSampler {
  double? _start;
  double _reference = 0;
  double _deltaSum = 0;
  int _samples = 0;

  void clear() {
    _start = null;
    _samples = 0;
    _deltaSum = 0;
  }

  double? add(double? angle, double seconds, {required bool moving}) {
    if (angle == null || !angle.isFinite || moving) {
      clear();
      return null;
    }
    if (_start == null ||
        seconds < _start! ||
        shortestAngle(angle - _reference).abs() > 2.5) {
      clear();
      _start = seconds;
      _reference = angle;
    }
    _samples++;
    _deltaSum += shortestAngle(angle - _reference);
    if (_samples < 6 || seconds - _start! < .45) return null;
    final result = shortestAngle(_reference + _deltaSum / _samples);
    clear();
    return result;
  }
}

/// Time-based output smoothing followed by a hard limit on steering travel.
class SteeringOutput {
  static const maxRate = 4.0; // Normalized units per second.
  double value = 0;

  void step(double target, double seconds, double smoothingSeconds) {
    if (seconds <= 0) return;
    final dt = math.min(seconds, .05);
    final blend = smoothingSeconds <= 0
        ? 1.0
        : 1 - math.exp(-dt / smoothingSeconds);
    final limit = maxRate * dt;
    final delta = ((target.clamp(-1.0, 1.0) - value) * blend).clamp(
      -limit,
      limit,
    );
    value = (value + delta).clamp(-1.0, 1.0);
  }

  void reset() => value = 0;
}
