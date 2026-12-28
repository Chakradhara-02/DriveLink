import 'dart:math' as math;

import 'package:drivelink/controller/cockpit_steering.dart';
import 'package:drivelink/controller/controller_input.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test('900 degree wheel wraps continuously, saturates and regrips', () {
    final wheel = ControllerInput()
      ..wheelLockRadians = wheelLockRadians(900)
      ..autoCenterSteering = false
      ..steeringDeadZone = 0;
    void begin(double angle) =>
        wheel.beginWheel(math.cos(angle), math.sin(angle));
    void move(double angle) =>
        wheel.moveWheel(math.cos(angle), math.sin(angle));
    begin(0);
    for (var turn = 1; turn <= 4; turn++) {
      move(turn * math.pi / 2);
    }
    expect(wheel.steering, closeTo(.8, 1e-10));
    wheel.releaseSteering();
    begin(-math.pi / 2);
    move(0);
    expect(wheel.steering, 1);
    move(math.pi / 2);
    expect(wheel.steering, 1);
    for (var turn = 0; turn >= -10; turn--) {
      move(turn * math.pi / 2);
    }
    expect(wheel.steering, -1);
    wheel.releaseSteering(canceled: true);
    expect(wheel.steering, 0);
    wheel.wheelLockRadians = wheelLockRadians(180);
    begin(0);
    move(math.pi / 2);
    expect(wheel.steering, 1);
  });

  test(
    'center crossing re-anchors, response stays bounded and auto-center works',
    () {
      final wheel = ControllerInput()
        ..wheelLockRadians = wheelLockRadians(900)
        ..steeringSensitivity = 2
        ..steeringDeadZone = .1;
      wheel.beginWheel(1, 0);
      wheel.moveWheel(math.cos(.2), math.sin(.2));
      expect(wheel.steering, 0);
      wheel.moveWheel(0, 0);
      wheel.moveWheel(-1, 0);
      expect(
        wheel.steeringPosition,
        closeTo(.2 / wheel.wheelLockRadians, 1e-10),
      );
      wheel.moveWheel(0, -1);
      expect(wheel.steering, greaterThan(.13));
      wheel.releaseSteering();
      expect(wheel.steeringPosition, 0);
    },
  );

  test('damping uses elapsed time, can be disabled and resets immediately', () {
    final output = CockpitDamping();
    final first = output.sample(1, 1, .04);
    expect(first, inExclusiveRange(0, 1));
    expect(output.sample(1, 1, .04), first);
    expect(output.sample(1, 1.016, .04), greaterThan(first));
    expect(output.sample(-5, 2, 0), -1);
    output.reset();
    expect(output.sample(0, 2, .04), 0);
  });

  test('display prefers effective steering, converts SDK sign, and validates fallback', () {
    expect(gameWheelPosition(.5, .8), -.5);
    expect(gameWheelPosition(0, .8), 0);
    expect(gameWheelPosition(double.nan, -.5), .5);
    expect(gameWheelPosition(null, 1.1), isNull);
  });
}
