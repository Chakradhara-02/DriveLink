import 'package:material_ui/material_ui.dart';

import '../controller/motion_steering.dart';
import '../controller/steering_response.dart';
import 'design_system.dart';

class SteeringCalibrationScreen extends StatelessWidget {
  const SteeringCalibrationScreen({required this.motion, super.key});

  final MotionSteering motion;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Steering calibration')),
    body: SafeArea(
      child: ListenableBuilder(
        listenable: motion,
        builder: (context, _) {
          final settings = motion.settings;
          final sensorStatus = switch (motion.status) {
            MotionStatus.waiting => 'Waiting for motion sensors',
            MotionStatus.fused => 'Gyroscope + accelerometer',
            MotionStatus.accelerometerOnly => 'Accelerometer-only fallback',
            MotionStatus.holdUpright => 'Hold the phone upright',
            MotionStatus.unavailable =>
              'Motion sensors unavailable. Use a touch steering mode.',
          };
          final readings = Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SectionTitle('Live readings'),
                const SizedBox(height: 6),
                Text(
                  sensorStatus,
                  style: const TextStyle(color: DriveColors.muted),
                ),
                const SizedBox(height: 14),
                Wrap(
                  spacing: 24,
                  runSpacing: 12,
                  children: [
                    _Reading('Raw tilt', _degrees(motion.rawAngle)),
                    _Reading('Filtered tilt', _degrees(motion.filteredAngle)),
                    _Reading(
                      'Steering output',
                      motion.output.toStringAsFixed(2),
                    ),
                  ],
                ),
                const SizedBox(height: 14),
                Text(
                  motion.calibrationMessage ??
                      (motion.calibrated
                          ? 'Neutral is calibrated.'
                          : 'Hold the phone upright like a steering wheel, then set neutral.'),
                ),
                const SizedBox(height: 12),
                FilledButton.icon(
                  onPressed: motion.canCalibrate
                      ? motion.calibrateNeutral
                      : null,
                  icon: const Icon(Icons.center_focus_strong),
                  label: const Text('Set neutral'),
                ),
              ],
            ),
          );
          final tuning = Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SectionTitle('Steering response'),
                const SizedBox(height: 8),
                _TuningSlider(
                  label: 'Full-lock tilt',
                  display: '${settings.fullLockDegrees.round()}°',
                  value: settings.fullLockDegrees,
                  min: 15,
                  max: 120,
                  divisions: 21,
                  onChanged: (value) => motion.updateSettings(
                    settings.copyWith(fullLockDegrees: value),
                  ),
                ),
                _TuningSlider(
                  label: 'Dead zone',
                  display: '${(settings.deadZone * 100).round()}%',
                  value: settings.deadZone,
                  min: 0,
                  max: .25,
                  divisions: 25,
                  onChanged: (value) =>
                      motion.updateSettings(settings.copyWith(deadZone: value)),
                ),
                _TuningSlider(
                  label: 'Sensitivity',
                  display: '${settings.sensitivity.toStringAsFixed(2)}×',
                  value: settings.sensitivity,
                  min: .5,
                  max: 2,
                  divisions: 30,
                  onChanged: (value) => motion.updateSettings(
                    settings.copyWith(sensitivity: value),
                  ),
                ),
                _TuningSlider(
                  label: 'Smoothing',
                  display: '${(settings.smoothingSeconds * 1000).round()} ms',
                  value: settings.smoothingSeconds,
                  min: 0,
                  max: .3,
                  divisions: 60,
                  onChanged: (value) => motion.updateSettings(
                    settings.copyWith(smoothingSeconds: value),
                  ),
                ),
                const Text('Response curve'),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final curve in SteeringCurve.values)
                      ChoiceChip(
                        label: Text(curve.label),
                        selected: settings.curve == curve,
                        onSelected: (_) => motion.updateSettings(
                          settings.copyWith(curve: curve),
                        ),
                      ),
                  ],
                ),
                Material(
                  type: MaterialType.transparency,
                  child: SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Invert steering'),
                    value: settings.inverted,
                    onChanged: (value) => motion.updateSettings(
                      settings.copyWith(inverted: value),
                    ),
                  ),
                ),
              ],
            ),
          );
          return PageFrame(
            children: [
              LayoutBuilder(
                builder: (context, viewport) {
                  if (viewport.maxWidth < 640) {
                    return Column(
                      crossAxisAlignment: CrossAxisAlignment.stretch,
                      children: [readings, const SizedBox(height: 16), tuning],
                    );
                  }
                  return Row(
                    crossAxisAlignment: CrossAxisAlignment.start,
                    children: [
                      Expanded(child: readings),
                      const SizedBox(width: 16),
                      Expanded(child: tuning),
                    ],
                  );
                },
              ),
            ],
          );
        },
      ),
    ),
  );

  static String _degrees(double? value) =>
      value == null ? '—' : '${value.toStringAsFixed(1)}°';
}

class _Reading extends StatelessWidget {
  const _Reading(this.label, this.value);

  final String label, value;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: const TextStyle(color: DriveColors.muted)),
      Text(value, style: Theme.of(context).textTheme.titleLarge),
    ],
  );
}

class _TuningSlider extends StatelessWidget {
  const _TuningSlider({
    required this.label,
    required this.display,
    required this.value,
    required this.min,
    required this.max,
    required this.divisions,
    required this.onChanged,
  });

  final String label, display;
  final double value, min, max;
  final int divisions;
  final ValueChanged<double> onChanged;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Row(
        mainAxisAlignment: MainAxisAlignment.spaceBetween,
        children: [Text(label), Text(display)],
      ),
      Semantics(
        label: label,
        child: Slider(
          value: value,
          min: min,
          max: max,
          divisions: divisions,
          label: display,
          onChanged: onChanged,
        ),
      ),
    ],
  );
}
