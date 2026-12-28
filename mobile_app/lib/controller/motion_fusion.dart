import 'dart:math' as math;

class MotionVector {
  const MotionVector(this.x, this.y, this.z);

  final double x, y, z;

  double get length => math.sqrt(dot(this));
  bool get isFinite => x.isFinite && y.isFinite && z.isFinite;

  MotionVector operator +(MotionVector other) =>
      MotionVector(x + other.x, y + other.y, z + other.z);
  MotionVector operator *(double factor) =>
      MotionVector(x * factor, y * factor, z * factor);
  double dot(MotionVector other) => x * other.x + y * other.y + z * other.z;
  MotionVector cross(MotionVector other) => MotionVector(
    y * other.z - z * other.y,
    z * other.x - x * other.z,
    x * other.y - y * other.x,
  );

  MotionVector unit() => this * (1 / length);
}

enum ScreenRotation { natural, quarter, half, threeQuarters }

/// Positive roll is clockwise as viewed by the driver. Android sensor axes are
/// defined in the hardware's natural orientation, independent of display rotation.
double? rollDegrees(MotionVector? gravity, ScreenRotation rotation) {
  if (gravity == null || !gravity.isFinite) return null;
  final magnitudeSquared = gravity.dot(gravity);
  if (magnitudeSquared <= 0) return null;
  final (x, y) = switch (rotation) {
    ScreenRotation.natural => (gravity.x, gravity.y),
    ScreenRotation.quarter => (-gravity.y, gravity.x),
    ScreenRotation.half => (-gravity.x, -gravity.y),
    ScreenRotation.threeQuarters => (gravity.y, -gravity.x),
  };
  if (x * x + y * y < magnitudeSquared * .35 * .35) return null;
  return math.atan2(-x, y) * 180 / math.pi;
}

/// A complementary filter on the three-dimensional up vector. Gyro integration
/// follows rapid motion while trusted gravity samples correct accumulated drift.
class MotionFusion {
  static const gravity = 9.80665;
  MotionVector? raw;
  MotionVector? filtered;
  int? _accelerometerTime, _gyroscopeTime;

  /// Returns whether the sample passed the gravity-magnitude check.
  bool accelerate(
    MotionVector value,
    int micros, {
    required bool usingGyroscope,
  }) {
    final previous = _accelerometerTime;
    if (!value.isFinite || (previous != null && micros <= previous)) {
      return false;
    }
    _accelerometerTime = micros;
    raw = value;
    final magnitude = value.length;
    if (magnitude < gravity * .8 || magnitude > gravity * 1.2) return false;
    final measured = value * (1 / magnitude);
    final estimate = filtered;
    if (estimate == null || previous == null) {
      filtered = measured;
    } else {
      final dt = math.min((micros - previous) / 1000000, .05);
      final blend = 1 - math.exp(-dt / (usingGyroscope ? .75 : .15));
      filtered = (estimate * (1 - blend) + measured * blend).unit();
    }
    return true;
  }

  bool rotate(MotionVector rate, int micros) {
    final previous = _gyroscopeTime;
    final speed = rate.length;
    if (!rate.isFinite ||
        speed > 35 ||
        (previous != null && micros <= previous)) {
      return false;
    }
    _gyroscopeTime = micros;
    final estimate = filtered;
    if (estimate == null || previous == null || speed == 0) return true;
    final dt = (micros - previous) / 1000000;
    if (dt > .08) return true; // Resume without integrating a stale gap.
    final axis = rate * (-1 / speed);
    final angle = speed * dt;
    final sine = math.sin(angle), cosine = math.cos(angle);
    // Rodrigues rotation of a world-fixed direction into the moving device frame.
    filtered =
        (estimate * cosine +
                axis.cross(estimate) * sine +
                axis * (axis.dot(estimate) * (1 - cosine)))
            .unit();
    return true;
  }

  void alignToGravity() {
    final measured = raw;
    if (measured != null && measured.length > 0) filtered = measured.unit();
  }

  void reset() {
    raw = filtered = null;
    _accelerometerTime = _gyroscopeTime = null;
  }
}
