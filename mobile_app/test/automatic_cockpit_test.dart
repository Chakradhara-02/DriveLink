import 'dart:convert';
import 'dart:io';

import 'package:drivelink/controller/automatic_input.dart';
import 'package:drivelink/controller/automatic_mapping.dart';
import 'package:drivelink/controller/cockpit_steering.dart';
import 'package:drivelink/controller/controller_input.dart';
import 'package:drivelink/network/receiver_link.dart';
import 'package:drivelink/network/telemetry_link.dart';
import 'package:drivelink/presentation/automatic_cockpit.dart';
import 'package:drivelink/presentation/controls/analog_controls.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  test('interlock, observed gear, duplicate requests and camera contract', () {
    final sent = <(String, String)>[];
    final commands = AutomaticInput((action, target) {
      sent.add((action, target));
      return true;
    });
    addTearDown(commands.dispose);
    final pan = jsonDecode(
      File('../protocol/fixtures/automatic-pan-v1.json').readAsStringSync(),
    );
    expect(automaticPanMapping['buttons'], {
      ...automaticMappingButtons,
      ...pan['buttons'],
    });
    expect(
      commands.select(DriveRange.drive, interlock: true),
      ShiftResult.brakeRequired,
    );
    expect(
      commands.select(DriveRange.neutral, interlock: true),
      ShiftResult.sent,
    );
    expect(
      commands.select(DriveRange.drive, interlock: true, brake: .15),
      ShiftResult.sent,
    );
    expect(
      commands.select(DriveRange.drive, interlock: true, brake: .8),
      ShiftResult.duplicate,
    );
    expect(commands.leverPosition(DriveRange.neutral), DriveRange.drive);
    commands.confirmRange(DriveRange.drive);
    expect(commands.leverPosition(DriveRange.fromGear(-2)), DriveRange.reverse);
    expect(DriveRange.fromGear(1.25), isNull);
    commands.pan(CameraPan.left);
    commands.pan(CameraPan.left);
    commands.pan(CameraPan.right);
    commands.pan(CameraPan.center);
    expect(sent.skip(2), [
      ('pan', 'camera_left'),
      ('pan', 'camera_right'),
      ('pan', 'center'),
    ]);
  });
  test('automatic profile agrees with the receiver and keeps gear selections exclusive', () {
    expect(
      jsonDecode(
        File('../protocol/fixtures/automatic-v1.json').readAsStringSync(),
      ),
      automaticMapping,
    );
    final sent = <(String, String)>[];
    final commands = AutomaticInput((action, target) {
      sent.add((action, target));
      return true;
    });
    addTearDown(commands.dispose);
    commands.select(DriveRange.drive);
    commands.select(DriveRange.drive);
    commands.select(DriveRange.reverse);
    commands.select(DriveRange.neutral);
    expect(commands.range, DriveRange.neutral);
    expect(sent, [
      ('select', 'range_drive'),
      ('select', 'range_reverse'),
      ('select', 'range_neutral'),
    ]);
    commands.press(CabButton.left);
    commands.press(CabButton.right);
    expect(commands.commanded(CabButton.left), isFalse);
    expect(commands.commanded(CabButton.right), isTrue);
    commands.reset();
    expect(commands.range, isNull);
    expect(commands.commanded(CabButton.right), isFalse);
  });

  testWidgets(
    'compact landscape cockpit has independent wheel, horn, brake and throttle contacts',
    (tester) async {
      tester.view.physicalSize = const Size(720, 320);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final input = ControllerInput()..wheelLockRadians = wheelLockRadians(900);
      final sent = <(String, String)>[];
      final commands = AutomaticInput((action, target) {
        sent.add((action, target));
        return true;
      });
      final resets = ValueNotifier(0);
      final link = ValueNotifier<LinkUpdate>((
        status: LinkStatus.connected,
        latency: 5,
        message: null,
      ));
      final telemetry = ValueNotifier(
        const TelemetryFrame(TelemetryStatus.live, {
          'speed_mps': 10,
          'rpm': 1300,
          'fuel_l': 100,
          'fuel_capacity_l': 200,
          'engine_on': true,
          'steering_effective': -.8,
          'displayed_gear': -2,
        }),
      );
      await tester.pumpWidget(
        MaterialApp(
          home: AutomaticCockpit(
            input: input,
            commands: commands,
            resets: resets,
            enabled: () => true,
            link: link,
            telemetry: telemetry,
            publishInput: () {},
          ),
        ),
      );
      expect(find.text('36'), findsOneWidget);
      expect(find.text('1300'), findsOneWidget);
      expect(find.text('100 L'), findsOneWidget);
      expect(find.text('ETS2 R2'), findsOneWidget);
      expect(
        tester
            .widget<VirtualSteeringWheel>(find.byType(VirtualSteeringWheel))
            .position,
        .8,
      );
      expect(input.frame().steering, 0);
      expect(find.byKey(const ValueKey(Pedal.clutch)), findsNothing);
      expect(find.byKey(const ValueKey(GearShift.up)), findsNothing);
      final wheel = tester.getRect(
        find.byKey(const ValueKey('automatic-wheel')),
      );
      final brake = tester.getRect(find.byKey(const ValueKey(Pedal.brake)));
      final gas = tester.getRect(find.byKey(const ValueKey(Pedal.accelerator)));
      final steer = await tester.startGesture(
        wheel.center.translate(0, -wheel.shortestSide * .32),
        pointer: 1,
      );
      final throttle = await tester.startGesture(
        gas.topCenter.translate(0, gas.height * .3),
        pointer: 2,
      );
      final braking = await tester.startGesture(brake.center, pointer: 3);
      final horn = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('automatic-horn'))),
        pointer: 4,
      );
      await steer.moveTo(wheel.center.translate(wheel.shortestSide * .32, 0));
      expect(input.frame().steering, greaterThan(.1));
      expect(input.frame().accelerator, closeTo(.7, .01));
      expect(input.frame().brake, closeTo(.5, .01));
      expect(sent.last, ('press', 'horn'));
      await horn.cancel();
      expect(sent.last, ('cancel', 'horn'));
      await throttle.cancel();
      expect(input.frame().accelerator, 0);
      expect(input.frame().brake, closeTo(.5, .01));
      input.reset();
      commands.reset();
      resets.value++;
      await braking.moveBy(const Offset(0, -20));
      await steer.moveBy(const Offset(10, 15));
      expect(input.frame().brake, 0);
      expect(input.frame().steering, 0);
      await braking.up();
      await steer.up();
      await tester.tap(find.byKey(const ValueKey(DriveRange.drive)));
      expect(commands.range, isNull);
      expect(find.text('BRAKE'), findsOneWidget);
      final heldBrake = await tester.startGesture(brake.center);
      final lever = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey(DriveRange.reverse))),
      );
      await lever.moveTo(
        tester.getCenter(find.byKey(const ValueKey(DriveRange.drive))),
      );
      expect(commands.range, isNull);
      await lever.up();
      expect(commands.range, DriveRange.drive);
      final camera = await tester.startGesture(
        tester.getCenter(find.byKey(const ValueKey('camera-swipe'))),
      );
      await camera.moveBy(const Offset(-32, 0));
      expect(sent.last, ('pan', 'camera_left'));
      await camera.moveBy(const Offset(64, 0));
      expect(sent.last, ('pan', 'camera_right'));
      await camera.cancel();
      expect(sent.last, ('pan', 'center'));
      expect(input.frame().brake, closeTo(.5, .01));
      await heldBrake.up();
      telemetry.value = const TelemetryFrame(TelemetryStatus.paused);
      await tester.pump(const Duration(seconds: 2));
      await tester.pumpAndSettle();
      expect(find.text('36'), findsNothing);
      expect(find.text('PAUSED'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
