import 'dart:math' as math;

import 'package:drivelink/controller/motion_fusion.dart';
import 'package:flutter_test/flutter_test.dart';

const g = MotionFusion.gravity;
const rest = MotionVector(0, g, 0);

MotionVector gravityAt(double degrees) {
  final radians = degrees * math.pi / 180;
  return MotionVector(-g * math.sin(radians), g * math.cos(radians), 0);
}

void main() {
  test('both landscape orientations preserve clockwise-right steering', () {
    for (final degrees in [-40.0, 0.0, 32.0]) {
      final gravity = gravityAt(degrees);
      expect(
        rollDegrees(
          MotionVector(gravity.y, -gravity.x, 0),
          ScreenRotation.quarter,
        ),
        closeTo(degrees, 1e-9),
      );
      expect(
        rollDegrees(
          MotionVector(-gravity.y, gravity.x, 0),
          ScreenRotation.threeQuarters,
        ),
        closeTo(degrees, 1e-9),
      );
    }
    expect(
      rollDegrees(const MotionVector(0, 0, g), ScreenRotation.quarter),
      isNull,
    );
  });

  test(
    'gyro follows motion between accelerometer samples and ignores stale gaps',
    () {
      final filter = MotionFusion()..accelerate(rest, 0, usingGyroscope: true);
      const clockwise = MotionVector(0, 0, -math.pi / 2);
      filter.rotate(clockwise, 0);
      for (var index = 1; index <= 25; index++) {
        filter.rotate(clockwise, index * 10000);
      }
      expect(
        rollDegrees(filter.filtered, ScreenRotation.natural),
        closeTo(22.5, .01),
      );
      filter.rotate(clockwise, 1000000);
      expect(
        rollDegrees(filter.filtered, ScreenRotation.natural),
        closeTo(22.5, .01),
      );
      expect(filter.rotate(clockwise, 900000), isFalse);
    },
  );

  test(
    'trustworthy gravity corrects gyro drift and rejects acceleration spikes',
    () {
      final filter = MotionFusion()..accelerate(rest, 0, usingGyroscope: true);
      for (var index = 0; index < 800; index++) {
        final micros = index * 10000;
        filter.rotate(const MotionVector(0, 0, -.12), micros);
        filter.accelerate(rest, micros, usingGyroscope: true);
      }
      final roll = rollDegrees(filter.filtered, ScreenRotation.natural)!;
      expect(roll, inExclusiveRange(0, 7));
      expect(
        filter.accelerate(
          const MotionVector(g * 2, 0, 0),
          8000000,
          usingGyroscope: true,
        ),
        isFalse,
      );
      expect(rollDegrees(filter.filtered, ScreenRotation.natural), roll);
    },
  );

  test(
    'accelerometer-only fallback filters steps and converges to a held angle',
    () {
      final filter = MotionFusion()..accelerate(rest, 0, usingGyroscope: false);
      final tilted = gravityAt(35);
      filter.accelerate(tilted, 10000, usingGyroscope: false);
      expect(
        rollDegrees(filter.filtered, ScreenRotation.natural),
        inExclusiveRange(0, 5),
      );
      for (var index = 2; index <= 100; index++) {
        filter.accelerate(tilted, index * 10000, usingGyroscope: false);
      }
      expect(
        rollDegrees(filter.filtered, ScreenRotation.natural),
        closeTo(35, .15),
      );
    },
  );
}
