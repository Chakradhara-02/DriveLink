import 'package:material_ui/material_ui.dart';

import '../controller/controller_input.dart';
import '../controller/steering_response.dart';
import 'design_system.dart';

class DrivingTuningScreen extends StatefulWidget {
  const DrivingTuningScreen({required this.input, super.key});

  final ControllerInput input;

  @override
  State<DrivingTuningScreen> createState() => _DrivingTuningScreenState();
}

class _DrivingTuningScreenState extends State<DrivingTuningScreen> {
  ControllerInput get input => widget.input;

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Driving controls')),
    body: SafeArea(
      child: PageFrame(
        children: [
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SectionTitle('Pedal sensitivity'),
                const SizedBox(height: 12),
                for (final pedal in Pedal.values) ...[
                  Row(
                    mainAxisAlignment: MainAxisAlignment.spaceBetween,
                    children: [
                      Text(pedal.label),
                      Text(
                        '${input.pedalSensitivity(pedal).toStringAsFixed(2)}×',
                      ),
                    ],
                  ),
                  Semantics(
                    label: '${pedal.label} sensitivity',
                    child: Slider(
                      value: input.pedalSensitivity(pedal),
                      min: .5,
                      max: 2,
                      divisions: 30,
                      onChanged: (value) => setState(
                        () => input.setPedalSensitivity(pedal, value),
                      ),
                    ),
                  ),
                ],
              ],
            ),
          ),
          const SizedBox(height: 12),
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.start,
              children: [
                const SectionTitle('Touch steering'),
                const SizedBox(height: 8),
                const Text('Response curve'),
                Wrap(
                  spacing: 8,
                  children: [
                    for (final curve in SteeringCurve.values)
                      ChoiceChip(
                        label: Text(curve.label),
                        selected: input.steeringCurve == curve,
                        onSelected: (_) =>
                            setState(() => input.steeringCurve = curve),
                      ),
                  ],
                ),
                Material(
                  type: MaterialType.transparency,
                  child: SwitchListTile(
                    contentPadding: EdgeInsets.zero,
                    title: const Text('Steering auto-centering'),
                    subtitle: const Text(
                      'Return the wheel or joystick to center when released.',
                    ),
                    value: input.autoCenterSteering,
                    onChanged: (value) =>
                        setState(() => input.autoCenterSteering = value),
                  ),
                ),
              ],
            ),
          ),
        ],
      ),
    ),
  );
}
