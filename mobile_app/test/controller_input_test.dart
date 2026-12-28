import 'dart:typed_data';

import 'package:crypto/crypto.dart';
import 'package:drivelink/controller/controller_input.dart';
import 'package:drivelink/controller/steering_response.dart';
import 'package:drivelink/network/protocol.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  test(
    'pedals clamp position, reject nonfinite samples, and tune independently',
    () {
      final input = ControllerInput();
      input.setPedal(Pedal.accelerator, .5);
      input.setPedal(Pedal.brake, .5);
      input.setPedalSensitivity(Pedal.accelerator, 2);
      expect(input.pedal(Pedal.accelerator), closeTo(2 / 3, .0001));
      expect(input.pedal(Pedal.brake), .5);
      input.setPedal(Pedal.accelerator, 3);
      input.setPedal(Pedal.brake, -5);
      input.setPedal(Pedal.clutch, double.nan);
      expect(input.frame().accelerator, 1);
      expect(input.frame().brake, 0);
      expect(input.frame().clutch, 0);
      input.setPedal(Pedal.clutch, double.infinity);
      expect(input.frame().clutch, 0);
    },
  );

  test(
    'joystick radial bounds and wheel release preserve only intended inputs',
    () {
      final input = ControllerInput()..autoCenterSteering = false;
      input.moveJoystick(1, 1);
      expect(input.steeringPosition, closeTo(.7071, .0001));
      expect(input.joystickY, closeTo(.7071, .0001));
      expect(input.frame().accelerator, greaterThan(.5));
      input.setPedal(Pedal.accelerator, .3);
      input.releaseSteering();
      expect(input.steering, greaterThan(.6));
      expect(input.frame().accelerator, .3);
      input.releaseSteering(canceled: true);
      expect(input.steering, 0);
      input.beginWheel(0, -1);
      input.moveWheel(.7, -.7);
      final angle = input.steering;
      expect(angle, greaterThan(0));
      input.steeringCurve = SteeringCurve.progressive;
      expect(input.steering, lessThan(angle));
      input.moveJoystick(double.nan, -1);
      expect(input.steering, 0);
      expect(input.frame().brake, 0);
    },
  );

  test(
    'momentary and maintained buttons remain independent and reset safely',
    () {
      final input = ControllerInput();
      expect(input.hold(DriveButton.horn, true), isTrue);
      expect(input.hold(DriveButton.horn, true), isFalse);
      expect(input.toggle(DriveButton.horn), isFalse);
      expect(input.toggle(DriveButton.leftIndicator), isTrue);
      expect(input.toggle(DriveButton.rightIndicator), isTrue);
      expect(input.hold(DriveButton.headlights, true), isFalse);
      expect(input.frame().buttons, {'horn', 'right_indicator'});
      expect(input.hold(DriveButton.horn, false), isTrue);
      expect(input.frame().buttons, {'right_indicator'});
      input.hold(DriveButton.camera, true);
      input.reset();
      expect(input.frame().buttons, isEmpty);
      expect(input.frame().accelerator, 0);
    },
  );

  test(
    'UDP encoding bounds even a malformed frame at the transport boundary',
    () {
      final packet = encodeInput(
        session: Uint8List(16),
        authenticator: Hmac(sha256, List.filled(32, 0)),
        sequence: 0,
        timestamp: 1,
        state: const ControllerFrame(
          steering: -20,
          accelerator: 8,
          brake: double.infinity,
          clutch: double.nan,
        ),
      );
      final data = ByteData.sublistView(packet);
      expect(data.getFloat32(38), -1);
      expect(data.getFloat32(42), 1);
      expect(data.getFloat32(46), 0);
      expect(data.getFloat32(50), 0);
    },
  );
}
