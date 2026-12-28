import 'dart:async';

import 'package:flutter/foundation.dart';

import '../sensors/steering_sensors.dart';
import 'motion_fusion.dart';
import 'steering_response.dart';

enum MotionStatus {
  waiting,
  fused,
  accelerometerOnly,
  holdUpright,
  unavailable,
}

/// Owns subscriptions and the motion steering session. Only the adapter knows
/// about Android; estimation and normalization are testable separately.
class MotionSteering extends ChangeNotifier {
  MotionSteering(this._sensors);

  final SteeringSensors _sensors;
  final _fusion = MotionFusion();
  final _sampler = NeutralSampler();
  final _output = SteeringOutput();
  final _clock = Stopwatch()..start();
  final List<StreamSubscription<Object?>> _subscriptions = [];
  Timer? _timer;
  bool _requested = false;
  bool _foreground = true;
  bool _accelerometerFailed = false;
  bool _displayFailed = false;
  int _generation = 0;
  int _lastTick = 0, _lastUi = 0;
  Object? _lastDisplay;
  int? _lastGravity, _lastGyro, _calibrationStarted;
  double _gyroSpeed = 0;
  ScreenRotation? _rotation;
  ScreenRotation? _neutralRotation;
  double? _neutral;

  SteeringSettings settings = const SteeringSettings();
  MotionStatus status = MotionStatus.waiting;
  String? calibrationMessage;
  double get output => _output.value;
  bool get calibrating => _calibrationStarted != null;
  bool get calibrated => _neutral != null && _rotation == _neutralRotation;
  bool get canCalibrate =>
      !calibrating &&
      status != MotionStatus.unavailable &&
      _gravityFresh(_clock.elapsedMicroseconds) &&
      rawAngle != null;
  double? get rawAngle => _angle(_fusion.raw, relative: calibrated);
  double? get filteredAngle => _angle(_fusion.filtered, relative: calibrated);

  double? _angle(MotionVector? gravity, {required bool relative}) {
    final rotation = _rotation;
    if (rotation == null) return null;
    final angle = rollDegrees(gravity, rotation);
    return angle == null || !relative
        ? angle
        : shortestAngle(angle - _neutral!);
  }

  void setRequested(bool value) {
    _requested = value;
    _sync();
  }

  void setForeground(bool value) {
    _foreground = value;
    _sync();
  }

  void _sync() {
    if (!_requested || !_foreground) {
      if (_timer != null) _stop();
    } else if (_timer == null && _sensors.supported) {
      _start();
    } else if (!_sensors.supported) {
      status = MotionStatus.unavailable;
      notifyListeners();
    }
  }

  void _start() {
    final generation = ++_generation;
    _rotation = null;
    status = MotionStatus.waiting;
    calibrationMessage = null;
    _accelerometerFailed = _displayFailed = false;
    _lastTick = _clock.elapsedMicroseconds;
    _subscriptions.addAll([
      _sensors.rotation().listen(
        (rotation) {
          if (generation != _generation || rotation == _rotation) return;
          if (_rotation != null) {
            _neutral = null;
            _calibrationStarted = null;
            _sampler.clear();
            calibrationMessage =
                'Screen rotated. Recalibrate in this orientation.';
          }
          if (_neutralRotation != rotation) _neutral = null;
          _rotation = rotation;
          _fusion.reset();
          _lastGravity = _lastGyro = null;
          _output.reset();
        },
        onError: (Object error) {
          if (generation == _generation) _displayFailed = true;
        },
      ),
      _sensors.accelerometer().listen(
        (sample) {
          if (generation == _generation) _onAccelerometer(sample);
        },
        onError: (Object error) {
          if (generation == _generation) _accelerometerFailed = true;
        },
        cancelOnError: true,
      ),
      _sensors.gyroscope().listen(
        (sample) {
          if (generation != _generation ||
              !_fusion.rotate(sample.vector, sample.micros)) {
            return;
          }
          _gyroSpeed = sample.vector.length;
          _lastGyro = _clock.elapsedMicroseconds;
        },
        onError: (Object error) {
          if (generation == _generation) _lastGyro = null;
        },
        cancelOnError: true,
      ),
    ]);
    _timer = Timer.periodic(const Duration(milliseconds: 10), (_) => _tick());
    notifyListeners();
  }

  bool _gyroFresh(int now) => _lastGyro != null && now - _lastGyro! < 160000;
  bool _gravityFresh(int now) =>
      _lastGravity != null && now - _lastGravity! < 350000;

  void _onAccelerometer(MotionSample sample) {
    final now = _clock.elapsedMicroseconds;
    final gyro = _gyroFresh(now);
    if (_lastGravity != null && now - _lastGravity! >= 350000) {
      _fusion.reset();
      _lastGravity = null;
    }
    final trusted = _fusion.accelerate(
      sample.vector,
      sample.micros,
      usingGyroscope: gyro,
    );
    if (trusted) _lastGravity = now;
    if (!calibrating) return;
    final angle = _sampler.add(
      trusted ? _angle(sample.vector, relative: false) : null,
      sample.micros / 1000000,
      moving: gyro && _gyroSpeed > .18,
    );
    if (angle == null) return;
    _neutral = angle;
    _neutralRotation = _rotation;
    _fusion.alignToGravity();
    _calibrationStarted = null;
    calibrationMessage = 'Neutral saved for this orientation.';
    _output.reset();
  }

  void calibrateNeutral() {
    if (!_gravityFresh(_clock.elapsedMicroseconds) ||
        rawAngle == null ||
        status == MotionStatus.unavailable) {
      calibrationMessage =
          'Hold the phone upright until motion readings appear.';
    } else {
      _sampler.clear();
      _calibrationStarted = _clock.elapsedMicroseconds;
      _output.reset();
      calibrationMessage = 'Hold the phone still in your neutral position.';
    }
    notifyListeners();
  }

  void updateSettings(SteeringSettings value) {
    settings = value;
    notifyListeners();
  }

  void centerOutput() => _output.reset();

  void _tick() {
    final now = _clock.elapsedMicroseconds;
    final dt = (now - _lastTick) / 1000000;
    _lastTick = now;
    final angle = filteredAngle;
    status = switch ((
      _accelerometerFailed || _displayFailed,
      _gravityFresh(now),
      angle,
    )) {
      (true, _, _) => MotionStatus.unavailable,
      (_, false, _) => MotionStatus.waiting,
      (_, _, null) => MotionStatus.holdUpright,
      _ =>
        _gyroFresh(now) ? MotionStatus.fused : MotionStatus.accelerometerOnly,
    };
    if (_calibrationStarted case final int started
        when now - started > 5000000) {
      _calibrationStarted = null;
      _sampler.clear();
      calibrationMessage =
          'Neutral was not captured. Hold still and try again.';
    }
    if (status == MotionStatus.waiting ||
        status == MotionStatus.unavailable ||
        calibrating ||
        !calibrated) {
      _output.reset();
    } else {
      _output.step(
        settings.normalize(angle ?? 0),
        dt,
        settings.smoothingSeconds,
      );
    }
    if (now - _lastUi >= 33000) {
      _lastUi = now;
      final display = (
        status,
        _rounded(rawAngle),
        _rounded(angle),
        (output * 100).round(),
        calibrationMessage,
        canCalibrate,
      );
      if (display != _lastDisplay) {
        _lastDisplay = display;
        notifyListeners();
      }
    }
  }

  static int? _rounded(double? angle) =>
      angle == null ? null : (angle * 10).round();

  void _stop() {
    _generation++;
    _timer?.cancel();
    _timer = null;
    for (final subscription in _subscriptions) {
      unawaited(subscription.cancel());
    }
    _subscriptions.clear();
    _lastGravity = _lastGyro = _calibrationStarted = null;
    _sampler.clear();
    _lastDisplay = null;
    _fusion.reset();
    _output.reset();
    status = MotionStatus.waiting;
  }

  @override
  void dispose() {
    _stop();
    super.dispose();
  }
}
