import 'dart:convert';
import 'dart:io';

import 'package:drivelink/network/telemetry_link.dart';
import 'package:drivelink/presentation/telemetry_screen.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:material_ui/material_ui.dart';

void main() {
  final fixture = jsonDecode(
    File('../protocol/fixtures/telemetry-v1.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  final message = fixture['message'] as Map<String, dynamic>;

  test('telemetry frame validates envelope and clears paused fields', () {
    expect(TelemetryFrame.decode(message).number('rpm'), 1350);
    expect(TelemetryFrame.decode(message).flag('parking_brake'), false);
    expect(
      TelemetryFrame.decode({...message, 'status': 'paused'}).number('rpm'),
      isNull,
    );
    expect(
      () => TelemetryFrame.decode({...message, 'version': 99}),
      throwsFormatException,
    );
  });

  testWidgets('dashboard converts units and hides values on pause', (
    tester,
  ) async {
    final frame = ValueNotifier(TelemetryFrame.decode(message));
    await tester.pumpWidget(MaterialApp(home: TelemetryScreen(frame: frame)));
    expect(find.text('72 km/h'), findsOneWidget);
    expect(find.text('90 °C'), findsOneWidget);
    await tester.tap(find.text('Imperial'));
    await tester.pump();
    expect(find.text('45 mph'), findsOneWidget);
    expect(find.text('194 °F'), findsOneWidget);
    frame.value = const TelemetryFrame(TelemetryStatus.paused);
    await tester.pump();
    expect(find.text('ETS2 paused'), findsOneWidget);
    expect(find.text('45 mph'), findsNothing);
    expect(tester.takeException(), isNull);
  });

  testWidgets(
    'wide dashboard shows independent navigation and trailer readings',
    (tester) async {
      tester.view.physicalSize = const Size(1000, 520);
      tester.view.devicePixelRatio = 1;
      addTearDown(tester.view.resetPhysicalSize);
      addTearDown(tester.view.resetDevicePixelRatio);
      final frame = ValueNotifier(TelemetryFrame.decode(message));
      await tester.pumpWidget(MaterialApp(home: TelemetryScreen(frame: frame)));
      await tester.scrollUntilVisible(find.text('Time remaining'), 150);
      expect(find.text('16.1 km'), findsOneWidget);
      expect(find.text('30 min'), findsOneWidget);
      expect(find.text('12 %'), findsOneWidget);
      expect(tester.takeException(), isNull);
    },
  );
}
