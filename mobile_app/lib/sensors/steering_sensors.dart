import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';
import 'package:sensors_plus/sensors_plus.dart';

import '../controller/motion_fusion.dart';
import '../diagnostics/performance_trace.dart';

typedef MotionSample = ({MotionVector vector, int micros});

abstract interface class SteeringSensors {
  bool get supported;
  Stream<MotionSample> accelerometer();
  Stream<MotionSample> gyroscope();
  Stream<ScreenRotation> rotation();
}

class AndroidSteeringSensors implements SteeringSensors {
  static const _display = EventChannel('drivelink/display_rotation');
  static const _sampling = Duration(milliseconds: 10);

  @override
  bool get supported =>
      !kIsWeb && defaultTargetPlatform == TargetPlatform.android;

  @override
  Stream<MotionSample> accelerometer() {
    final meter = performanceTraceEnabled
        ? SensorRateMeter('accelerometer')
        : null;
    return accelerometerEventStream(samplingPeriod: _sampling).map((event) {
      final micros = event.timestamp.microsecondsSinceEpoch;
      meter?.add(micros);
      return (vector: MotionVector(event.x, event.y, event.z), micros: micros);
    });
  }

  @override
  Stream<MotionSample> gyroscope() {
    final meter = performanceTraceEnabled ? SensorRateMeter('gyroscope') : null;
    return gyroscopeEventStream(samplingPeriod: _sampling).map((event) {
      final micros = event.timestamp.microsecondsSinceEpoch;
      meter?.add(micros);
      return (vector: MotionVector(event.x, event.y, event.z), micros: micros);
    });
  }

  @override
  Stream<ScreenRotation> rotation() => _display.receiveBroadcastStream().map(
    (value) => ScreenRotation.values[value as int],
  );
}
