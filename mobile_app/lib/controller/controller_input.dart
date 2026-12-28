import 'dart:math' as math;

import 'controller_frame.dart';
import 'steering_response.dart';

enum DriveMode {
  motion('Gyroscope steering'),
  wheel('Touch steering wheel'),
  joystick('Touch joystick');

  const DriveMode(this.label);
  final String label;
}

enum Pedal {
  clutch('Clutch'),
  brake('Brake'),
  accelerator('Accelerator');

  const Pedal(this.label);
  final String label;
}

enum DriveButton {
  horn('horn', momentary: true),
  leftIndicator('left_indicator'),
  rightIndicator('right_indicator'),
  headlights('headlights'),
  parkingBrake('parking_brake'),
  cruiseControl('cruise_control'),
  camera('camera', momentary: true);

  const DriveButton(this.wireName, {this.momentary = false});
  final String wireName;
  final bool momentary;
}

enum GearShift { down, up }

/// Authoritative touch input. Rendering and haptics never change these values.
class ControllerInput {
  static const wheelTravel = math.pi * .75;
  static const _stickPedalDeadZone = .15;

  final Map<Pedal, double> _pedals = {};
  final Map<Pedal, InputResponse> _responses = {};
  final Set<DriveButton> _buttons = {};
  Set<String>? _wireButtons;
  math.Point<double>? _wheelPoint;
  double _steeringPosition = 0;
  double _joystickY = 0;
  SteeringCurve steeringCurve = SteeringCurve.linear;
  double steeringSensitivity = 1;
  double steeringDeadZone = touchResponse.deadZone;
  bool autoCenterSteering = true;
  double wheelLockRadians = wheelTravel;

  double get steeringPosition => _steeringPosition;
  double get joystickY => _joystickY;
  double get steering => shapeSteering(
    _steeringPosition,
    deadZone: steeringDeadZone,
    sensitivity: steeringSensitivity,
    curve: steeringCurve,
  );

  InputResponse responseFor(Pedal pedal) => _responses[pedal] ?? pedalResponse;
  double pedalSensitivity(Pedal pedal) => responseFor(pedal).sensitivity;
  double pedal(Pedal pedal) => _shapePedal(_pedals[pedal] ?? 0, pedal);
  bool isActive(DriveButton button) => _buttons.contains(button);

  void setPedalSensitivity(Pedal pedal, double gain) {
    final response = responseFor(pedal);
    _responses[pedal] = (
      sensitivity: gain.isFinite ? gain.clamp(.5, 2.0) : 1.0,
      deadZone: response.deadZone,
      curve: response.curve,
    );
  }

  void setPedalResponse(Pedal pedal, InputResponse response) =>
      _responses[pedal] = response;

  void setPedal(Pedal pedal, double position) {
    _pedals[pedal] = boundedAxis(position);
  }

  void beginWheel(double x, double y) {
    _wheelPoint = _wheelContact(x, y);
  }

  void moveWheel(double x, double y) {
    final point = _wheelContact(x, y);
    final previous = _wheelPoint;
    _wheelPoint = point;
    if (previous == null || point == null) return;
    final angle = math.atan2(
      previous.x * point.y - previous.y * point.x,
      previous.x * point.x + previous.y * point.y,
    );
    _steeringPosition = boundedAxis(
      _steeringPosition + angle / wheelLockRadians,
      minimum: -1,
    );
  }

  static math.Point<double>? _wheelContact(double x, double y) {
    if (!x.isFinite || !y.isFinite) return null;
    final scale = math.max(1.0, math.max(x.abs(), y.abs()));
    final point = math.Point(x / scale, y / scale);
    return point.x * point.x + point.y * point.y < .15 * .15 ? null : point;
  }

  void moveJoystick(double x, double y) {
    if (!x.isFinite || !y.isFinite) {
      centerSteering();
      return;
    }
    final scale = math.max(1.0, math.max(x.abs(), y.abs()));
    x /= scale;
    y /= scale;
    final radius = math.max(1.0, math.sqrt(x * x + y * y));
    _steeringPosition = x / radius;
    _joystickY = y / radius;
  }

  void releaseSteering({bool canceled = false}) {
    _wheelPoint = null;
    _joystickY = 0;
    if (autoCenterSteering || canceled) _steeringPosition = 0;
  }

  void centerSteering() => releaseSteering(canceled: true);

  bool toggle(DriveButton button) {
    if (button.momentary) return false;
    _wireButtons = null;
    if (!_buttons.remove(button)) {
      if (button == DriveButton.leftIndicator) {
        _buttons.remove(DriveButton.rightIndicator);
      }
      if (button == DriveButton.rightIndicator) {
        _buttons.remove(DriveButton.leftIndicator);
      }
      _buttons.add(button);
    }
    return true;
  }

  bool hold(DriveButton button, bool pressed) {
    if (!button.momentary) return false;
    final changed = pressed ? _buttons.add(button) : _buttons.remove(button);
    if (changed) _wireButtons = null;
    return changed;
  }

  void reset() {
    centerSteering();
    _pedals.clear();
    _buttons.clear();
    _wireButtons = null;
  }

  ControllerFrame frame({double? steeringOverride}) => ControllerFrame(
    steering: boundedAxis(steeringOverride ?? steering, minimum: -1),
    accelerator: math.max(
      pedal(Pedal.accelerator),
      _stickPedal(_joystickY, Pedal.accelerator),
    ),
    brake: math.max(pedal(Pedal.brake), _stickPedal(-_joystickY, Pedal.brake)),
    clutch: pedal(Pedal.clutch),
    buttons: _wireButtons ??= _buttons.isEmpty
        ? const <String>{}
        : Set.unmodifiable(_buttons.map((button) => button.wireName)),
  );

  double _stickPedal(double position, Pedal target) => _shapePedal(
    boundedAxis((position - _stickPedalDeadZone) / (1 - _stickPedalDeadZone)),
    target,
  );

  double _shapePedal(double position, Pedal target) {
    final response = responseFor(target);
    return shapeSteering(
      position,
      deadZone: response.deadZone,
      curve: response.curve,
      sensitivity: response.sensitivity,
    );
  }
}
