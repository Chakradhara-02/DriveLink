import 'package:crypto/crypto.dart';
import 'package:drivelink/controller/motion_fusion.dart';
import 'package:drivelink/drivelink_app.dart';
import 'package:drivelink/network/protocol.dart';
import 'package:drivelink/sensors/steering_sensors.dart';
import 'package:flutter_test/flutter_test.dart';

import 'dart:convert';
import 'dart:io';

class _UnavailableSensors implements SteeringSensors {
  const _UnavailableSensors();

  @override
  bool get supported => false;
  @override
  Stream<MotionSample> accelerometer() => const Stream.empty();
  @override
  Stream<MotionSample> gyroscope() => const Stream.empty();
  @override
  Stream<ScreenRotation> rotation() => const Stream.empty();
}

void main() {
  testWidgets('DriveLink opens manual connection and discovery controls', (
    tester,
  ) async {
    var discoveryCalls = 0;
    await tester.pumpWidget(
      DriveLinkApp(
        discover: () async {
          discoveryCalls++;
          return [];
        },
      ),
    );
    await tester.pumpAndSettle();
    expect(find.text('DriveLink'), findsOneWidget);
    await tester.tap(find.text('PC offline'));
    await tester.pumpAndSettle();
    expect(discoveryCalls, 1);
    expect(find.text('Discover receivers'), findsOneWidget);
    expect(find.text('PC IPv4 address'), findsOneWidget);
    await tester.ensureVisible(find.text('Pair with PC'));
    await tester.tap(find.text('Pair with PC'));
    await tester.pumpAndSettle();
    expect(
      find.text('Enter an IPv4 address, TCP port, and input rate.'),
      findsOneWidget,
    );
  });

  test('binary encoder matches the shared fixture', () async {
    final file = File('../protocol/fixtures/receiver-v2.json');
    final fixture =
        jsonDecode(await file.readAsString()) as Map<String, dynamic>;
    final packet = encodeInput(
      session: fromHex(fixture['session'], 16),
      authenticator: Hmac(sha256, fromHex(fixture['key'], 32)),
      sequence: fixture['sequence'] as int,
      timestamp: fixture['timestamp_ms'] as int,
      state: ControllerFrame(
        steering: fixture['steering'] as double,
        accelerator: fixture['accelerator'] as double,
        brake: fixture['brake'] as double,
        clutch: fixture['clutch'] as double,
        buttons: (fixture['buttons'] as List).cast<String>().toSet(),
      ),
    );
    expect(packet, fromHex(fixture['packet_hex'], 90));
  });

  testWidgets('offers three steering modes and opens live calibration', (
    tester,
  ) async {
    await tester.pumpWidget(
      const DriveLinkApp(steeringSensors: _UnavailableSensors()),
    );
    await tester.pumpAndSettle();
    for (final mode in [
      'Gyroscope steering',
      'Touch steering wheel',
      'Touch joystick',
    ]) {
      expect(find.text(mode), findsOneWidget);
    }
    final calibration = find.text('Steering calibration');
    await tester.dragFrom(const Offset(400, 540), const Offset(0, -350));
    await tester.pumpAndSettle();
    await tester.tap(calibration);
    await tester.pumpAndSettle();
    expect(find.text('Raw tilt'), findsOneWidget);
    expect(find.text('Filtered tilt'), findsOneWidget);
    expect(find.text('Steering output'), findsOneWidget);
    expect(
      find.text('Motion sensors unavailable. Use a touch steering mode.'),
      findsOneWidget,
    );
  });
}
