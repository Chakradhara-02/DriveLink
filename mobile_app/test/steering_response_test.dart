import 'package:drivelink/controller/steering_response.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  const linear = SteeringSettings(
    fullLockDegrees: 60,
    deadZone: 0,
    curve: SteeringCurve.linear,
  );

  test(
    'normalizes both directions and saturates at the configured full lock',
    () {
      expect(linear.normalize(30), .5);
      expect(linear.normalize(-30), -.5);
      expect(linear.normalize(120), 1);
      expect(linear.normalize(-120), -1);
      expect(linear.normalize(double.nan), 0);
      expect(linear.copyWith(fullLockDegrees: 30).normalize(30), 1);
      expect(linear.copyWith(inverted: true).normalize(30), -.5);
    },
  );

  test(
    'dead zone is symmetric and rescales the remaining travel continuously',
    () {
      final settings = linear.copyWith(deadZone: .1);
      expect(settings.normalize(6), 0);
      expect(settings.normalize(-6), 0);
      expect(settings.normalize(6.01), lessThan(.001));
      expect(settings.normalize(33), closeTo(.5, 1e-9));
      expect(settings.normalize(-60), -1);
    },
  );

  test(
    'response curves and sensitivity change mid-travel but keep full lock',
    () {
      final progressive = linear.copyWith(curve: SteeringCurve.progressive);
      final responsive = linear.copyWith(curve: SteeringCurve.responsive);
      expect(progressive.normalize(30), lessThan(.5));
      expect(responsive.normalize(30), greaterThan(.5));
      expect(progressive.normalize(-30), -progressive.normalize(30));
      expect(linear.copyWith(sensitivity: .5).normalize(30), lessThan(.5));
      expect(linear.copyWith(sensitivity: 2).normalize(30), greaterThan(.5));
      for (final settings in [
        progressive,
        responsive,
        linear.copyWith(sensitivity: .5),
        linear.copyWith(sensitivity: 2),
      ]) {
        expect(settings.normalize(60), 1);
        expect(settings.normalize(-60), -1);
      }
    },
  );

  test(
    'neutral capture rejects motion and averages over the angle boundary',
    () {
      final sampler = NeutralSampler();
      for (var index = 0; index < 6; index++) {
        expect(sampler.add(179, index * .05, moving: false), isNull);
      }
      expect(sampler.add(179, .3, moving: true), isNull);
      double? center;
      for (var index = 0; index < 6; index++) {
        center = sampler.add(
          index.isEven ? 179 : -179,
          .4 + index * .1,
          moving: false,
        );
      }
      expect(center!.abs(), closeTo(180, .2));
      expect(shortestAngle(-170 - center), closeTo(10, .2));
    },
  );

  test('smoothing and slew limiting prevent instant changes and overshoot', () {
    final output = SteeringOutput()..step(1, .01, 0);
    expect(output.value, closeTo(.04, 1e-9));
    output.step(-1, 1, 0);
    expect(output.value, closeTo(-.16, 1e-9));
    output.reset();
    output.step(.2, .01, .15);
    expect(output.value, inExclusiveRange(0, .04));
    for (var index = 0; index < 100; index++) {
      output.step(.2, .01, .15);
    }
    expect(output.value, closeTo(.2, .001));
  });
}
