import 'package:material_ui/material_ui.dart';

import '../controller/cockpit_steering.dart';

class AutomaticTuningDialog extends StatefulWidget {
  const AutomaticTuningDialog({required this.tuning, super.key});

  final CockpitTuning tuning;

  @override
  State<AutomaticTuningDialog> createState() => _AutomaticTuningDialogState();
}

class _AutomaticTuningDialogState extends State<AutomaticTuningDialog> {
  late double _rotation = widget.tuning.rotation;
  late double _deadZone = widget.tuning.deadZone;
  late double _sensitivity = widget.tuning.sensitivity;
  late double _damping = widget.tuning.damping;
  late bool _gyro = widget.tuning.gyro;
  late bool _center = widget.tuning.autoCenter;
  late bool _interlock = widget.tuning.brakeInterlock;
  late bool _camera = widget.tuning.cameraPan;

  @override
  Widget build(BuildContext context) => AlertDialog(
    title: const Text('Cockpit settings'),
    scrollable: true,
    content: SizedBox(
      width: 460,
      child: Column(
        mainAxisSize: MainAxisSize.min,
        children: [
          _toggle('Gyroscope steering', _gyro, (v) => _gyro = v),
          _slider(
            'Wheel rotation · ${_rotation.round()}°',
            _rotation,
            180,
            900,
            24,
            (v) => _rotation = v,
          ),
          if (!_gyro) ...[
            _slider(
              'Touch dead zone · ${(_deadZone * 100).toStringAsFixed(1)}%',
              _deadZone,
              0,
              .2,
              40,
              (v) => _deadZone = v,
            ),
            _slider(
              'Touch sensitivity · ${_sensitivity.toStringAsFixed(2)}×',
              _sensitivity,
              .5,
              2,
              30,
              (v) => _sensitivity = v,
            ),
            _slider(
              'Touch damping · ${(_damping * 1000).round()} ms',
              _damping,
              0,
              .20,
              40,
              (v) => _damping = v,
            ),
            _toggle('Auto-center touch wheel', _center, (v) => _center = v),
          ],
          _toggle(
            'Require brake for Drive and Reverse',
            _interlock,
            (v) => _interlock = v,
          ),
          _toggle(
            'Camera swipe (16 vJoy buttons)',
            _camera,
            (v) => _camera = v,
          ),
        ],
      ),
    ),
    actions: [
      TextButton(
        onPressed: () => Navigator.pop(context),
        child: const Text('Cancel'),
      ),
      FilledButton(
        onPressed: () => Navigator.pop<CockpitTuning>(context, (
          rotation: _rotation,
          deadZone: _deadZone,
          sensitivity: _sensitivity,
          damping: _damping,
          gyro: _gyro,
          autoCenter: _center,
          brakeInterlock: _interlock,
          cameraPan: _camera,
        )),
        child: const Text('Apply'),
      ),
    ],
  );

  Widget _toggle(String label, bool value, ValueChanged<bool> update) =>
      SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(label),
        value: value,
        onChanged: (value) => setState(() => update(value)),
      );

  Widget _slider(
    String label,
    double value,
    double min,
    double max,
    int divisions,
    ValueChanged<double> update,
  ) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label),
      Slider(
        value: value,
        min: min,
        max: max,
        divisions: divisions,
        onChanged: (value) => setState(() => update(value)),
      ),
    ],
  );
}
