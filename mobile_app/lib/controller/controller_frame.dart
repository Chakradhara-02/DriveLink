/// The sampled driving state, independent of pointer handling and transport.
class ControllerFrame {
  const ControllerFrame({
    this.steering = 0,
    this.accelerator = 0,
    this.brake = 0,
    this.clutch = 0,
    this.buttons = const {},
  });

  final double steering, accelerator, brake, clutch;
  final Set<String> buttons;
}

double boundedAxis(double value, {double minimum = 0}) =>
    value.isFinite ? value.clamp(minimum, 1.0) : 0;
