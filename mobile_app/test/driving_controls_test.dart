import 'package:drivelink/controller/controller_input.dart';
import 'package:drivelink/drivelink_app.dart';
import 'package:drivelink/presentation/haptic_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';
import 'package:flutter_test/flutter_test.dart';

Finder control<T>(T key) => find.byKey(ValueKey<T>(key));

Future<void> openWheel(
  WidgetTester tester,
  ControllerInput input, {
  HapticService? haptics,
}) async {
  await tester.pumpWidget(
    DriveLinkApp(controllerInput: input, hapticService: haptics),
  );
  await tester.pumpAndSettle();
  await tester.tap(find.text('Open cockpit'));
  await tester.pumpAndSettle();
  expect(find.text('Touch steering wheel'), findsOneWidget);
}

void main() {
  testWidgets(
    'three fingers steer, accelerate and brake without stealing a pointer',
    (tester) async {
      final input = ControllerInput();
      await openWheel(tester, input);
      final wheel = tester.getRect(control('steering-wheel'));
      final idleClutch = tester.widget(control(Pedal.clutch));
      final gas = tester.getRect(control(Pedal.accelerator));
      final brake = tester.getRect(control(Pedal.brake));
      final wheelFinger = await tester.startGesture(
        wheel.center.translate(0, -wheel.shortestSide / 4),
        pointer: 1,
      );
      final gasFinger = await tester.startGesture(
        gas.topCenter.translate(0, .2 * gas.height),
        pointer: 2,
      );
      final brakeFinger = await tester.startGesture(
        brake.topCenter.translate(0, .65 * brake.height),
        pointer: 3,
      );
      final extraFinger = await tester.startGesture(
        gas.topCenter.translate(0, .8 * gas.height),
        pointer: 4,
      );
      await wheelFinger.moveTo(
        wheel.center.translate(wheel.shortestSide / 4, 0),
      );
      await tester.pump();
      expect(input.frame().steering, greaterThan(.5));
      expect(input.frame().accelerator, closeTo(.8, .01));
      expect(input.frame().brake, closeTo(.35, .01));
      expect(
        identical(tester.widget(control(Pedal.clutch)), idleClutch),
        isTrue,
      );
      await extraFinger.up();
      await wheelFinger.cancel();
      expect(input.frame().steering, 0);
      expect(input.frame().accelerator, closeTo(.8, .01));
      await gasFinger.moveTo(gas.topCenter.translate(0, -12));
      expect(input.frame().accelerator, 1);
      await gasFinger.cancel();
      expect(input.frame().accelerator, 0);
      expect(input.frame().brake, closeTo(.35, .01));
      await brakeFinger.up();
      expect(input.frame().brake, 0);
    },
  );

  testWidgets(
    'momentary buttons release on cancellation and toggles commit on a completed tap',
    (tester) async {
      final input = ControllerInput();
      final feedback = <MethodCall>[];
      const channel = MethodChannel('drivelink/haptics');
      tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(channel, (
        call,
      ) async {
        if (call.method == 'play') {
          feedback.add(call);
        }
        return null;
      });
      addTearDown(() {
        tester.binding.defaultBinaryMessenger.setMockMethodCallHandler(
          channel,
          null,
        );
      });
      await openWheel(
        tester,
        input,
        haptics: HapticService()
          ..available = true
          ..amplitude = true,
      );
      final horn = await tester.startGesture(
        tester.getCenter(control(DriveButton.horn)),
        pointer: 1,
      );
      final lights = await tester.startGesture(
        tester.getCenter(control(DriveButton.headlights)),
        pointer: 2,
      );
      expect(input.frame().buttons, {'horn'});
      await lights.cancel();
      expect(input.frame().buttons, {'horn'});
      await tester.tap(control(DriveButton.headlights));
      expect(input.frame().buttons, {'horn', 'headlights'});
      await horn.cancel();
      expect(input.frame().buttons, {'headlights'});
      final camera = await tester.startGesture(
        tester.getCenter(control(DriveButton.camera)),
        pointer: 5,
      );
      expect(input.frame().buttons, {'headlights', 'camera'});
      await camera.up();
      expect(input.frame().buttons, {'headlights'});
      await tester.tap(control(DriveButton.headlights));
      expect(input.frame().buttons, isEmpty);
      expect(feedback, isNotEmpty);
      expect((feedback.first.arguments as Map)['times'], [18]);
    },
  );

  testWidgets(
    'backgrounding resets input and an old touch cannot re-arm after resume',
    (tester) async {
      final input = ControllerInput();
      await openWheel(tester, input);
      final gas = tester.getRect(control(Pedal.accelerator));
      final stale = await tester.startGesture(gas.center, pointer: 1);
      await tester.tap(control(DriveButton.parkingBrake));
      expect(input.frame().accelerator, greaterThan(0));
      expect(input.isActive(DriveButton.parkingBrake), isTrue);

      for (final state in [
        AppLifecycleState.inactive,
        AppLifecycleState.hidden,
        AppLifecycleState.paused,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      expect(input.frame().accelerator, 0);
      expect(input.frame().buttons, isEmpty);
      for (final state in [
        AppLifecycleState.hidden,
        AppLifecycleState.inactive,
        AppLifecycleState.resumed,
      ]) {
        tester.binding.handleAppLifecycleStateChanged(state);
      }
      await stale.moveTo(gas.topCenter.translate(0, 12));
      expect(input.frame().accelerator, 0);
      await stale.up();

      final fresh = await tester.startGesture(gas.center, pointer: 2);
      expect(input.frame().accelerator, greaterThan(0));
      await fresh.up();
    },
  );
}
