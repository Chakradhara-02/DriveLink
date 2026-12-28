import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../controller/controller_input.dart';
import '../controller/layout_profile.dart';
import '../controller/motion_steering.dart';
import '../network/receiver_link.dart';
import 'controls/analog_controls.dart';
import 'controls/control_surface.dart';
import 'controls/digital_controls.dart';
import 'design_system.dart';
import 'layout_canvas.dart';

class DriveScreen extends StatefulWidget {
  const DriveScreen({
    required this.input,
    required this.mode,
    required this.resets,
    required this.enabled,
    required this.status,
    required this.shift,
    required this.publishInput,
    required this.motion,
    required this.openCalibration,
    required this.openTuning,
    this.layout,
    super.key,
  });

  final ControllerInput input;
  final DriveMode mode;
  final ValueListenable<int> resets;
  final bool Function() enabled;
  final ValueListenable<LinkUpdate> status;
  final ValueChanged<GearShift> shift;
  final VoidCallback publishInput;
  final MotionSteering motion;
  final VoidCallback openCalibration, openTuning;
  final LayoutProfile? layout;

  @override
  State<DriveScreen> createState() => _DriveScreenState();
}

class _DriveScreenState extends State<DriveScreen> {
  ControllerInput get input => widget.input;
  late final _wheel = ValueNotifier(_steeringVisual);
  late final _pedalValues = {
    for (final pedal in Pedal.values) pedal: ValueNotifier(input.pedal(pedal)),
  };
  late final _buttonValues = {
    for (final button in DriveButton.values)
      button: ValueNotifier(input.isActive(button)),
  };

  (double, double, double) get _steeringVisual =>
      (input.steeringPosition, input.steering, input.joystickY);

  @override
  void initState() {
    super.initState();
    widget.resets.addListener(_refreshValues);
  }

  @override
  void didUpdateWidget(covariant DriveScreen oldWidget) {
    super.didUpdateWidget(oldWidget);
    if (oldWidget.resets != widget.resets) {
      oldWidget.resets.removeListener(_refreshValues);
      widget.resets.addListener(_refreshValues);
    }
    if (oldWidget.resets != widget.resets || oldWidget.input != input) {
      _refreshValues();
    }
  }

  void _refreshValues() {
    _wheel.value = _steeringVisual;
    for (final entry in _pedalValues.entries) {
      entry.value.value = input.pedal(entry.key);
    }
    _refreshButtons();
    // The tuning screen can change whether the center-steering action is shown.
    setState(() {});
  }

  void _refreshButtons() {
    for (final entry in _buttonValues.entries) {
      entry.value.value = input.isActive(entry.key);
    }
  }

  @override
  void dispose() {
    widget.resets.removeListener(_refreshValues);
    _wheel.dispose();
    for (final value in _pedalValues.values) {
      value.dispose();
    }
    for (final value in _buttonValues.values) {
      value.dispose();
    }
    super.dispose();
  }

  void _releaseSteering(ControlRelease release) {
    input.releaseSteering(canceled: release == ControlRelease.cancel);
    _wheel.value = _steeringVisual;
    widget.publishInput();
  }

  Widget _steering() => RepaintBoundary(
    child: widget.mode == DriveMode.motion
        ? _MotionDisplay(motion: widget.motion)
        : ValueListenableBuilder(
            valueListenable: _wheel,
            builder: (context, visual, _) => widget.mode == DriveMode.wheel
                ? VirtualSteeringWheel(
                    key: const ValueKey('steering-wheel'),
                    position: visual.$1,
                    value: visual.$2,
                    resets: widget.resets,
                    enabled: widget.enabled,
                    onStart: (point) => input.beginWheel(point.dx, point.dy),
                    onTurn: (point) {
                      input.moveWheel(point.dx, point.dy);
                      _wheel.value = _steeringVisual;
                    },
                    onEnd: _releaseSteering,
                  )
                : VirtualJoystick(
                    key: const ValueKey('steering-joystick'),
                    position: Offset(visual.$1, visual.$3),
                    resets: widget.resets,
                    enabled: widget.enabled,
                    onPosition: (point) {
                      input.moveJoystick(point.dx, point.dy);
                      _wheel.value = _steeringVisual;
                    },
                    onEnd: _releaseSteering,
                  ),
          ),
  );

  Widget _pedals() => Row(
    children: [
      for (final pedal in Pedal.values) ...[
        if (pedal != Pedal.clutch) const SizedBox(width: 6),
        Expanded(child: _pedal(pedal)),
      ],
    ],
  );

  Widget _pedal(Pedal pedal) => RepaintBoundary(
    child: ValueListenableBuilder(
      valueListenable: _pedalValues[pedal]!,
      builder: (context, position, _) => AnalogPedal(
        key: ValueKey(pedal),
        pedal: pedal,
        value: position,
        resets: widget.resets,
        enabled: widget.enabled,
        onPosition: (value) {
          input.setPedal(pedal, value);
          _pedalValues[pedal]!.value = input.pedal(pedal);
        },
        onRelease: () {
          input.setPedal(pedal, 0);
          _pedalValues[pedal]!.value = 0;
          widget.publishInput();
        },
      ),
    ),
  );

  Widget _customCockpit(LayoutProfile layout) => LayoutCanvas(
    controls: layout.controls,
    buildControl: (placement, size) {
      final control = placement.kind;
      final Widget surface;
      if (control == LayoutControl.steering) {
        surface = _steering();
      } else if (control == LayoutControl.gears) {
        surface = _shifter(
          placement.width * size.width >= placement.height * size.height
              ? Axis.horizontal
              : Axis.vertical,
        );
      } else if (control.pedal case final pedal?) {
        surface = _pedal(pedal);
      } else {
        surface = _button(control.button!, control.label);
      }
      final color = placement.color;
      return Opacity(
        opacity: placement.opacity,
        child: color == null
            ? surface
            : ColorFiltered(
                colorFilter: ColorFilter.mode(
                  Color(0xff000000 | color),
                  BlendMode.color,
                ),
                child: surface,
              ),
      );
    },
  );

  Widget _shifter(Axis axis) => GearShifter(
    axis: axis,
    resets: widget.resets,
    enabled: widget.enabled,
    onShift: widget.shift,
  );

  Widget _button(DriveButton button, String label) => ValueListenableBuilder(
    valueListenable: _buttonValues[button]!,
    builder: (context, active, _) {
      if (button.momentary) {
        return MomentaryDrivingButton(
          key: ValueKey(button),
          label: label,
          pressed: active,
          resets: widget.resets,
          enabled: widget.enabled,
          onHold: (pressed) {
            if (!input.hold(button, pressed)) return;
            _refreshButtons();
            widget.publishInput();
          },
        );
      }
      return ToggleDrivingButton(
        key: ValueKey(button),
        label: label,
        selected: active,
        resets: widget.resets,
        enabled: widget.enabled,
        onToggle: () {
          input.toggle(button);
          _refreshButtons();
          widget.publishInput();
        },
      );
    },
  );

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(
      title: Text(widget.mode.label),
      actions: [
        if (widget.mode == DriveMode.motion)
          IconButton(
            tooltip: 'Steering calibration',
            onPressed: widget.openCalibration,
            icon: const Icon(Icons.center_focus_strong),
          ),
        if (widget.mode != DriveMode.motion && !input.autoCenterSteering)
          IconButton(
            tooltip: 'Center steering',
            onPressed: () {
              if (!widget.enabled()) return;
              input.centerSteering();
              _wheel.value = _steeringVisual;
              widget.publishInput();
            },
            icon: const Icon(Icons.center_focus_strong),
          ),
        if (widget.layout == null)
          IconButton(
            tooltip: 'Driving controls',
            onPressed: widget.openTuning,
            icon: const Icon(Icons.tune),
          ),
        ValueListenableBuilder(
          valueListenable: widget.status,
          builder: (context, update, _) {
            final connected = update.status == LinkStatus.connected;
            final label = connected
                ? '${update.latency?.round() ?? '–'} ms RTT'
                : update.status == LinkStatus.retrying
                ? 'Reconnecting'
                : 'PC offline';
            return Padding(
              padding: const EdgeInsets.only(right: 10),
              child: StatusPill(
                label,
                color: connected ? DriveColors.green : DriveColors.muted,
              ),
            );
          },
        ),
      ],
    ),
    body: SafeArea(
      child: LayoutBuilder(
        builder: (context, viewport) {
          final layout = widget.layout;
          if (layout != null) {
            return ValueListenableBuilder(
              valueListenable: widget.status,
              child: Expanded(child: _customCockpit(layout)),
              builder: (context, status, cockpit) => Column(
                children: [
                  if (status.status == LinkStatus.connected &&
                      status.message != null)
                    Padding(
                      padding: const EdgeInsets.all(8),
                      child: Text(
                        status.message!,
                        textAlign: TextAlign.center,
                        style: const TextStyle(color: DriveColors.amber),
                      ),
                    ),
                  cockpit!,
                ],
              ),
            );
          }
          final wide = viewport.maxWidth >= 540;
          return Padding(
            padding: const EdgeInsets.all(10),
            child: Column(
              children: [
                Expanded(
                  child: wide
                      ? Row(
                          children: [
                            Expanded(flex: 3, child: _steering()),
                            const SizedBox(width: 8),
                            SizedBox(width: 66, child: _shifter(Axis.vertical)),
                            const SizedBox(width: 8),
                            Expanded(flex: 4, child: _pedals()),
                          ],
                        )
                      : Column(
                          children: [
                            Expanded(flex: 3, child: _steering()),
                            const SizedBox(height: 8),
                            Expanded(flex: 2, child: _pedals()),
                            const SizedBox(height: 8),
                            SizedBox(
                              height: 48,
                              child: _shifter(Axis.horizontal),
                            ),
                          ],
                        ),
                ),
                const SizedBox(height: 8),
                Wrap(
                  alignment: WrapAlignment.center,
                  spacing: 5,
                  runSpacing: 5,
                  children: [
                    for (final (button, label) in _buttons)
                      SizedBox(
                        width: 72,
                        height: 48,
                        child: _button(button, label),
                      ),
                  ],
                ),
              ],
            ),
          );
        },
      ),
    ),
  );

  static const _buttons = [
    (DriveButton.horn, 'Horn'),
    (DriveButton.leftIndicator, 'Left signal'),
    (DriveButton.rightIndicator, 'Right signal'),
    (DriveButton.headlights, 'Lights'),
    (DriveButton.parkingBrake, 'Parking brake'),
    (DriveButton.cruiseControl, 'Cruise'),
    (DriveButton.camera, 'Camera'),
  ];
}

class _MotionDisplay extends StatelessWidget {
  const _MotionDisplay({required this.motion});

  final MotionSteering motion;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: motion,
    builder: (context, _) {
      final output = motion.output;
      final label = switch (motion.status) {
        MotionStatus.unavailable => 'Sensors unavailable',
        MotionStatus.holdUpright => 'Hold the phone upright',
        MotionStatus.waiting => 'Waiting for motion',
        _ when !motion.calibrated => 'Calibrate neutral',
        MotionStatus.accelerometerOnly => 'Accelerometer steering',
        MotionStatus.fused => 'Motion steering',
      };
      return Panel(
        child: Center(
          child: FittedBox(
            fit: BoxFit.scaleDown,
            child: Column(
              mainAxisSize: MainAxisSize.min,
              children: [
                Transform.rotate(
                  angle: output * 1.2,
                  child: const Icon(
                    Icons.adjust,
                    color: DriveColors.blue,
                    size: 48,
                  ),
                ),
                Text(output.toStringAsFixed(2)),
                Text(
                  label,
                  textAlign: TextAlign.center,
                  style: const TextStyle(color: DriveColors.muted),
                ),
              ],
            ),
          ),
        ),
      );
    },
  );
}
