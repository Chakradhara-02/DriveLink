import 'package:drivelink/network/input_cadence.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  testWidgets('late wakeups skip old slots instead of sending bursts', (
    tester,
  ) async {
    var time = 0;
    final updates = <int>[];
    final cadence = InputCadence(() => time, () => updates.add(time));
    cadence.start(60);
    time = 85000;
    await tester.pump(const Duration(milliseconds: 85));
    expect(updates, [85000]);
    time = 101000;
    await tester.pump(const Duration(milliseconds: 16));
    expect(updates, [85000, 101000]);
    cadence.cancel();
    time += 100000;
    await tester.pump(const Duration(milliseconds: 100));
    expect(updates, hasLength(2));
  });

  testWidgets('cadence can switch between idle and driving cleanly', (
    tester,
  ) async {
    var time = 0, updates = 0;
    final cadence = InputCadence(() => time, () => updates++);
    cadence.start(60);
    cadence.start(10);
    time = 99000;
    await tester.pump(const Duration(milliseconds: 99));
    expect(updates, 0);
    time = 100000;
    await tester.pump(const Duration(milliseconds: 1));
    expect(updates, 1);
    cadence.cancel();
  });
}
