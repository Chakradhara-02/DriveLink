import 'dart:convert';
import 'dart:io';

import 'package:drivelink/controller/telemetry_events.dart';
import 'package:drivelink/network/telemetry_link.dart';
import 'package:drivelink/presentation/haptic_service.dart';
import 'package:flutter/services.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  final fixture = jsonDecode(
    File('../protocol/fixtures/telemetry-events-v1.json').readAsStringSync(),
  ) as Map<String, dynamic>;
  final before = fixture['before'] as Map<String, dynamic>;
  final after = fixture['after'] as Map<String, dynamic>;

  test('event-only samples do not invalidate dashboard visuals', () {
    final first = TelemetryFrame(TelemetryStatus.live, before);
    expect(
      first.sameDisplayAs(
        TelemetryFrame(TelemetryStatus.live, {
          ...before,
          'sample_ms': 2000,
          'vertical_accel_mps2': 4,
          'effective_brake': .8,
        }),
      ),
      isTrue,
    );
    expect(
      first.sameDisplayAs(TelemetryFrame(TelemetryStatus.live, after)),
      isFalse,
    );
    expect(
      first.sameDisplayAs(const TelemetryFrame(TelemetryStatus.paused)),
      isFalse,
    );
  });

  test(
    'haptics enforce priority, cooldown, toggles and background cancellation',
    () async {
      final calls = <MethodCall>[];
      const channel = MethodChannel('drivelink/haptics');
      final messenger =
          TestDefaultBinaryMessengerBinding.instance.defaultBinaryMessenger;
      messenger.setMockMethodCallHandler(channel, (call) async {
        calls.add(call);
        return null;
      });
      addTearDown(() => messenger.setMockMethodCallHandler(channel, null));
      final service = HapticService()
        ..available = true
        ..amplitude = true;
      service.play(HapticEffect.rpm);
      service.play(HapticEffect.button);
      service.play(HapticEffect.button);
      service.play(HapticEffect.collision, .8);
      service.play(HapticEffect.engineStart);
      service.setActive(false);
      service.play(HapticEffect.connectionLost);
      await Future<void>.delayed(Duration.zero);
      expect(calls.map((call) => call.method), ['play', 'play', 'cancel']);
      expect((calls[1].arguments as Map)['levels'], [143, 0, 106]);
    },
  );

  test('confirmed changes and inferred effects fire once for a new sample', () {
    final detector = TelemetryEvents();
    final events = <HapticEvent>[];
    void sample(Map<String, Object?> values) => detector.observe(
      TelemetryFrame(TelemetryStatus.live, values),
      0,
      events.add,
    );
    sample(before);
    expect(events, isEmpty);
    sample(after);
    expect(events.map((event) => event.effect), [
      HapticEffect.gear,
      HapticEffect.engineStart,
      HapticEffect.collision,
      HapticEffect.hardBrake,
      HapticEffect.roughRoad,
      HapticEffect.rpm,
    ]);
    expect(events[2].strength, closeTo(.85, .001));
    events.clear();
    sample(after);
    sample({...after, 'sample_ms': 1200});
    expect(events, isEmpty);
    sample({
      ...after,
      'sample_ms': 1300,
      'engine_on': false,
      'body_wear': 0.02,
    });
    expect(events.map((event) => event.effect), [HapticEffect.engineStop]);
  });

  test('pause, missing data and long sample gaps reset the event baseline', () {
    final detector = TelemetryEvents();
    final events = <HapticEvent>[];
    void sample(TelemetryFrame frame) => detector.observe(frame, 0, events.add);
    sample(TelemetryFrame(TelemetryStatus.live, before));
    sample(const TelemetryFrame(TelemetryStatus.paused));
    sample(TelemetryFrame(TelemetryStatus.live, after));
    sample(
      TelemetryFrame(TelemetryStatus.live, {...before, 'sample_ms': 2000}),
    );
    sample(const TelemetryFrame(TelemetryStatus.live, {'sample_ms': 2100}));
    sample(
      const TelemetryFrame(TelemetryStatus.live, {
        'sample_ms': 2200,
        'speed_mps': 0,
      }),
    );
    expect(detector.hasGear, isFalse);
    expect(events, isEmpty);
  });
}
