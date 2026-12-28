import 'dart:async';
import 'dart:math' as math;

import 'package:drivelink/controller/motion_fusion.dart';
import 'package:drivelink/controller/motion_steering.dart';
import 'package:drivelink/sensors/steering_sensors.dart';
import 'package:flutter_test/flutter_test.dart';

class _Sensors implements SteeringSensors {
  final acceleration = StreamController<MotionSample>.broadcast(sync: true);
  final angularRate = StreamController<MotionSample>.broadcast(sync: true);
  final display = StreamController<ScreenRotation>.broadcast(sync: true);

  @override
  bool get supported => true;
  @override
  Stream<MotionSample> accelerometer() => acceleration.stream;
  @override
  Stream<MotionSample> gyroscope() => angularRate.stream;
  @override
  Stream<ScreenRotation> rotation() => display.stream;

  void tilt(double degrees, int micros) {
    final angle = degrees * math.pi / 180;
    // A 90°-rotated Android display has its up axis along native +X.
    acceleration.add((
      vector: MotionVector(
        MotionFusion.gravity * math.cos(angle),
        MotionFusion.gravity * math.sin(angle),
        0,
      ),
      micros: micros,
    ));
  }
}

Future<void> _waitFor(bool Function() condition) async {
  final watch = Stopwatch()..start();
  while (!condition() && watch.elapsedMilliseconds < 1500) {
    await Future<void>.delayed(const Duration(milliseconds: 15));
  }
  expect(condition(), isTrue);
}

void main() {
  test('captures landscape neutral without gyro, then resets on stale input or rotation', () async {
    final sensors = _Sensors();
    final motion = MotionSteering(sensors);
    addTearDown(() async {
      motion.dispose();
      await Future.wait([
        sensors.display.close(),
        sensors.acceleration.close(),
        sensors.angularRate.close(),
      ]);
    });
    motion.setRequested(true);
    sensors.display.add(ScreenRotation.quarter);
    sensors.angularRate.addError(StateError('No gyroscope'));
    sensors.tilt(12, 0);
    await _waitFor(() => motion.status == MotionStatus.accelerometerOnly);
    expect(motion.output, 0);
    motion.calibrateNeutral();
    for (var index = 1; index <= 11; index++) {
      sensors.tilt(12, index * 50000);
    }
    expect(motion.calibrated, isTrue);
    expect(motion.filteredAngle, closeTo(0, .01));
    for (var index = 12; index <= 27; index++) {
      sensors.tilt(46, index * 50000);
    }
    await _waitFor(() => motion.output > .1);
    await _waitFor(() => motion.status == MotionStatus.waiting);
    expect(motion.output, 0);
    sensors.display.add(ScreenRotation.threeQuarters);
    expect(motion.calibrated, isFalse);
    motion.setForeground(false);
    expect(sensors.acceleration.hasListener, isFalse);
    expect(motion.output, 0);
  });
}
