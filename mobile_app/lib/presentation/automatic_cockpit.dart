import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:material_ui/material_ui.dart';

import '../controller/automatic_input.dart';
import '../controller/cockpit_steering.dart';
import '../controller/controller_input.dart';
import '../controller/motion_steering.dart';
import '../network/receiver_link.dart';
import '../network/telemetry_link.dart';
import 'controls/analog_controls.dart';
import 'controls/control_surface.dart';
import 'design_system.dart';
import 'haptic_service.dart';
import 'range_lever.dart';

class AutomaticCockpit extends StatefulWidget {
  const AutomaticCockpit({
    required this.input,
    required this.commands,
    required this.resets,
    required this.enabled,
    required this.link,
    required this.telemetry,
    required this.publishInput,
    this.tuning,
    this.motion,
    this.resetWheelOutput,
    this.onTune,
    this.onCalibrate,
    super.key,
  });

  final ControllerInput input;
  final AutomaticInput commands;
  final ValueListenable<int> resets;
  final bool Function() enabled;
  final ValueListenable<LinkUpdate> link;
  final ValueListenable<TelemetryFrame> telemetry;
  final VoidCallback publishInput;
  final ValueListenable<CockpitTuning>? tuning;
  final MotionSteering? motion;
  final VoidCallback? resetWheelOutput;
  final ValueChanged<BuildContext>? onTune, onCalibrate;

  @override
  State<AutomaticCockpit> createState() => _AutomaticCockpitState();
}

class _AutomaticCockpitState extends State<AutomaticCockpit> {
  CockpitTuning get _tuning => widget.tuning?.value ?? defaultCockpitTuning;
  late final _wheel = ValueNotifier(widget.input.steeringPosition);
  bool _wheelTouch = false;
  late final _pedals = {
    for (final pedal in [Pedal.brake, Pedal.accelerator])
      pedal: ValueNotifier(widget.input.pedal(pedal)),
  };

  @override
  void initState() {
    super.initState();
    widget.resets.addListener(_refresh);
    widget.telemetry.addListener(_showWheel);
    widget.motion?.addListener(_showWheel);
    widget.tuning?.addListener(_refresh);
    _showWheel();
  }

  void _refresh() {
    _wheelTouch = false;
    _showWheel();
    for (final entry in _pedals.entries) {
      entry.value.value = widget.input.pedal(entry.key);
    }
  }

  void _showWheel() {
    final frame = widget.telemetry.value;
    final game = frame.status == TelemetryStatus.live
        ? gameWheelPosition(
            frame.number('steering_effective'),
            frame.number('steering_input'),
          )
        : null;
    final local = _tuning.gyro
        ? widget.motion?.output ?? 0
        : widget.input.steeringPosition;
    _wheel.value = _wheelTouch ? local : (game ?? local);
  }

  @override
  void dispose() {
    widget.resets.removeListener(_refresh);
    widget.telemetry.removeListener(_showWheel);
    widget.motion?.removeListener(_showWheel);
    widget.tuning?.removeListener(_refresh);
    _wheel.dispose();
    for (final pedal in _pedals.values) {
      pedal.dispose();
    }
    super.dispose();
  }

  Widget _steering() => RepaintBoundary(
    child: Stack(
      fit: StackFit.expand,
      children: [
        ValueListenableBuilder(
          valueListenable: _wheel,
          builder: (_, position, _) => VirtualSteeringWheel(
            key: const ValueKey('automatic-wheel'),
            position: position,
            value: widget.input.steering,
            automotive: true,
            lockRadians: widget.input.wheelLockRadians,
            resets: widget.resets,
            enabled: () => !_tuning.gyro && widget.enabled(),
            onStart: (point) {
              _wheelTouch = true;
              widget.input.beginWheel(point.dx, point.dy);
              _showWheel();
            },
            onTurn: (point) {
              widget.input.moveWheel(point.dx, point.dy);
              _showWheel();
            },
            onEnd: (release) {
              widget.input.releaseSteering(
                canceled: release == ControlRelease.cancel,
              );
              _wheelTouch = false;
              if (release == ControlRelease.cancel) {
                widget.resetWheelOutput?.call();
              }
              _showWheel();
              widget.publishInput();
            },
          ),
        ),
        LayoutBuilder(
          builder: (_, box) {
            final size = (box.biggest.shortestSide * .23).clamp(38.0, 72.0);
            return Center(
              child: SizedBox.square(
                dimension: size,
                child: ClipOval(
                  child: ListenableBuilder(
                    listenable: widget.commands,
                    builder: (_, _) => ControlSurface(
                      key: const ValueKey('automatic-horn'),
                      label: 'Horn',
                      resets: widget.resets,
                      enabled: widget.enabled,
                      onDown: (_, _) {
                        HapticScope.button(context);
                        widget.commands.horn(true);
                      },
                      onEnd: (release) => widget.commands.horn(
                        false,
                        canceled: release == ControlRelease.cancel,
                      ),
                      semanticActions: {
                        if (widget.commands.commanded(CabButton.horn))
                          const CustomSemanticsAction(
                            label: 'Release horn',
                          ): () =>
                              widget.commands.horn(false)
                        else
                          const CustomSemanticsAction(label: 'Press horn'): () {
                            if (widget.enabled()) widget.commands.horn(true);
                          },
                      },
                      child: _SwitchFace(
                        icon: Icons.volume_up_rounded,
                        active: widget.commands.commanded(CabButton.horn),
                      ),
                    ),
                  ),
                ),
              ),
            );
          },
        ),
      ],
    ),
  );

  Widget _pedal(Pedal pedal) => RepaintBoundary(
    child: ValueListenableBuilder(
      valueListenable: _pedals[pedal]!,
      builder: (_, value, _) => AnalogPedal(
        key: ValueKey(pedal),
        pedal: pedal,
        value: value,
        automotive: true,
        resets: widget.resets,
        enabled: widget.enabled,
        onPosition: (position) {
          widget.input.setPedal(pedal, position);
          _pedals[pedal]!.value = widget.input.pedal(pedal);
        },
        onRelease: () {
          widget.input.setPedal(pedal, 0);
          _pedals[pedal]!.value = 0;
          widget.publishInput();
        },
      ),
    ),
  );

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.tuning ?? widget.resets,
    builder: (context, _) => _cockpit(context),
  );

  Widget _cockpit(BuildContext context) => Scaffold(
    body: SafeArea(
      child: Padding(
        padding: const EdgeInsets.fromLTRB(8, 4, 8, 8),
        child: Column(
          children: [
            Row(
              children: [
                IconButton(
                  tooltip: 'Exit cockpit',
                  onPressed: () => Navigator.maybePop(context),
                  icon: const Icon(Icons.arrow_back_rounded),
                  visualDensity: VisualDensity.compact,
                ),
                const Expanded(
                  child: Text(
                    'ETS2 AUTOMATIC',
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                    style: TextStyle(
                      letterSpacing: 1.7,
                      fontSize: 13,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                ),
                if (_tuning.gyro && widget.onCalibrate != null)
                  IconButton(
                    tooltip: 'Calibrate gyro',
                    onPressed: () => widget.onCalibrate!(context),
                    icon: const Icon(Icons.center_focus_strong),
                    visualDensity: VisualDensity.compact,
                  ),
                if (widget.onTune != null)
                  IconButton(
                    tooltip: 'Cockpit settings',
                    onPressed: () => widget.onTune!(context),
                    icon: const Icon(Icons.tune),
                    visualDensity: VisualDensity.compact,
                  ),
                ValueListenableBuilder(
                  valueListenable: widget.link,
                  builder: (_, link, _) => StatusPill(
                    switch (link.status) {
                      LinkStatus.connected =>
                        link.latency == null
                            ? 'PC linked'
                            : '${link.latency!.round()} ms RTT',
                      LinkStatus.connecting ||
                      LinkStatus.retrying => 'Connecting',
                      LinkStatus.rejected => 'Pairing rejected',
                      LinkStatus.offline => 'PC offline',
                    },
                    color: link.status == LinkStatus.connected
                        ? DriveColors.green
                        : DriveColors.amber,
                  ),
                ),
              ],
            ),
            ValueListenableBuilder(
              valueListenable: widget.link,
              builder: (_, link, _) => link.message == null
                  ? const SizedBox.shrink()
                  : Padding(
                      padding: const EdgeInsets.only(bottom: 4),
                      child: Text(
                        link.message!,
                        maxLines: 2,
                        overflow: TextOverflow.ellipsis,
                        textAlign: TextAlign.center,
                        style: const TextStyle(
                          color: DriveColors.amber,
                          fontSize: 11,
                        ),
                      ),
                    ),
            ),
            Expanded(
              child: LayoutBuilder(
                builder: (_, box) {
                  final center = _CenterConsole(
                    commands: widget.commands,
                    resets: widget.resets,
                    enabled: widget.enabled,
                    telemetry: widget.telemetry,
                    cameraPan: _tuning.cameraPan,
                  );
                  final drive = Panel(
                    padding: const EdgeInsets.all(5),
                    child: Row(
                      children: [
                        Expanded(
                          flex: 5,
                          child: RangeLever(
                            commands: widget.commands,
                            resets: widget.resets,
                            enabled: widget.enabled,
                            telemetry: widget.telemetry,
                            brake: () => widget.input.pedal(Pedal.brake),
                            interlock: _tuning.brakeInterlock,
                          ),
                        ),
                        const SizedBox(width: 4),
                        Expanded(flex: 7, child: _pedal(Pedal.brake)),
                        const SizedBox(width: 4),
                        Expanded(flex: 7, child: _pedal(Pedal.accelerator)),
                      ],
                    ),
                  );
                  if (box.maxWidth < 510 && box.maxHeight > box.maxWidth) {
                    // Used while rotating, or on a device that does not honor orientation locks.
                    return Column(
                      children: [
                        Expanded(
                          flex: 4,
                          child: Row(
                            children: [
                              Expanded(child: _steering()),
                              const SizedBox(width: 5),
                              Expanded(child: drive),
                            ],
                          ),
                        ),
                        const SizedBox(height: 6),
                        Expanded(flex: 5, child: center),
                      ],
                    );
                  }
                  return Row(
                    children: [
                      Expanded(flex: 30, child: _steering()),
                      const SizedBox(width: 7),
                      Expanded(flex: 41, child: center),
                      const SizedBox(width: 7),
                      Expanded(flex: 29, child: drive),
                    ],
                  );
                },
              ),
            ),
          ],
        ),
      ),
    ),
  );
}

class _CenterConsole extends StatelessWidget {
  const _CenterConsole({
    required this.commands,
    required this.resets,
    required this.enabled,
    required this.telemetry,
    required this.cameraPan,
  });

  final AutomaticInput commands;
  final ValueListenable<int> resets;
  final bool Function() enabled;
  final ValueListenable<TelemetryFrame> telemetry;
  final bool cameraPan;

  bool? _vehicleStatus(CabButton button, TelemetryFrame frame) =>
      switch (button) {
        CabButton.left => frame.flag('left_indicator'),
        CabButton.right => frame.flag('right_indicator'),
        CabButton.lights => frame.flag('low_beam'),
        CabButton.beams => frame.flag('high_beam'),
        CabButton.hazards => switch ((
          frame.flag('left_indicator'),
          frame.flag('right_indicator'),
        )) {
          (final bool left, final bool right) => left && right,
          _ => null,
        },
        CabButton.cruise => frame.flag('cruise_on'),
        CabButton.parking => frame.flag('parking_brake'),
        CabButton.engine => frame.flag('engine_on'),
        _ => null,
      };

  void _commit(BuildContext context, CabButton button) {
    if (!enabled()) return;
    HapticScope.button(context);
    commands.press(button, current: _vehicleStatus(button, telemetry.value));
  }

  @override
  Widget build(BuildContext context) => Panel(
    padding: const EdgeInsets.all(6),
    child: Column(
      children: [
        Expanded(
          flex: 3,
          child: _CameraSurface(
            commands: commands,
            resets: resets,
            enabled: () => cameraPan && enabled(),
            child: ValueListenableBuilder(
              valueListenable: telemetry,
              builder: (_, frame, _) => _Instruments(frame: frame),
            ),
          ),
        ),
        const SizedBox(height: 6),
        Expanded(
          flex: 5,
          child: LayoutBuilder(
            builder: (_, box) {
              final columns = box.maxWidth >= 245 ? 5 : 3;
              final rows = (_switches.length / columns).ceil();
              return GridView.count(
                padding: EdgeInsets.zero,
                physics: const NeverScrollableScrollPhysics(),
                crossAxisCount: columns,
                crossAxisSpacing: 4,
                mainAxisSpacing: 4,
                mainAxisExtent: ((box.maxHeight - 4 * (rows - 1)) / rows).clamp(
                  1,
                  double.infinity,
                ),
                children: [
                  for (final (button, label, icon) in _switches)
                    _CabSwitch(
                      key: ValueKey(button),
                      button: button,
                      label: label,
                      icon: icon,
                      resets: resets,
                      enabled: enabled,
                      telemetry: telemetry,
                      commands: commands,
                      status: (frame) => _vehicleStatus(button, frame),
                      onPress: () => _commit(context, button),
                    ),
                ],
              );
            },
          ),
        ),
      ],
    ),
  );

  static const _switches = [
    (CabButton.left, 'Left', Icons.arrow_left_rounded),
    (CabButton.right, 'Right', Icons.arrow_right_rounded),
    (CabButton.lights, 'Lights', Icons.lightbulb_outline),
    (CabButton.beams, 'High beam', Icons.flash_on_outlined),
    (CabButton.hazards, 'Hazards', Icons.warning_amber_rounded),
    (CabButton.wipers, 'Wipers', Icons.water_drop_outlined),
    (CabButton.cruise, 'Cruise', Icons.speed_rounded),
    (CabButton.parking, 'Park', Icons.local_parking_rounded),
    (CabButton.engine, 'Engine', Icons.power_settings_new_rounded),
    (CabButton.camera, 'Camera', Icons.videocam_outlined),
  ];
}

class _CabSwitch extends StatefulWidget {
  const _CabSwitch({
    required this.button,
    required this.label,
    required this.icon,
    required this.resets,
    required this.enabled,
    required this.telemetry,
    required this.commands,
    required this.status,
    required this.onPress,
    super.key,
  });

  final CabButton button;
  final String label;
  final IconData icon;
  final ValueListenable<int> resets;
  final bool Function() enabled;
  final ValueListenable<TelemetryFrame> telemetry;
  final AutomaticInput commands;
  final bool? Function(TelemetryFrame) status;
  final VoidCallback onPress;

  @override
  State<_CabSwitch> createState() => _CabSwitchState();
}

class _CabSwitchState extends State<_CabSwitch> {
  int? _pressedAt;

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: Listenable.merge([
      widget.telemetry,
      widget.commands,
      widget.resets,
    ]),
    builder: (_, _) {
      final active =
          widget.status(widget.telemetry.value) ??
          widget.commands.commanded(widget.button);
      return ControlSurface(
        label: widget.label,
        resets: widget.resets,
        enabled: widget.enabled,
        toggled: widget.button.latched ? active : null,
        onDown: (_, _) => setState(() => _pressedAt = widget.resets.value),
        onEnd: (release) {
          setState(() => _pressedAt = null);
          if (release == ControlRelease.tap) widget.onPress();
        },
        semanticTap: widget.onPress,
        child: _SwitchFace(
          label: widget.label,
          icon: widget.icon,
          active: active || _pressedAt == widget.resets.value,
          warning:
              widget.button == CabButton.hazards ||
              widget.button == CabButton.parking,
        ),
      );
    },
  );
}

class _SwitchFace extends StatelessWidget {
  const _SwitchFace({
    this.label,
    required this.icon,
    required this.active,
    this.warning = false,
  });

  final String? label;
  final IconData icon;
  final bool active, warning;

  @override
  Widget build(BuildContext context) {
    final accent = warning ? DriveColors.amber : DriveColors.blue;
    return AnimatedContainer(
      duration: const Duration(milliseconds: 95),
      alignment: Alignment.center,
      decoration: BoxDecoration(
        color: active
            ? Color.alphaBlend(
                accent.withValues(alpha: .19),
                DriveColors.raised,
              )
            : DriveColors.raised,
        border: Border(
          bottom: BorderSide(
            color: active ? accent : DriveColors.line,
            width: 2,
          ),
        ),
      ),
      child: FittedBox(
        fit: BoxFit.scaleDown,
        child: Padding(
          padding: const EdgeInsets.all(3),
          child: Column(
            mainAxisSize: MainAxisSize.min,
            children: [
              Icon(
                icon,
                size: label == null ? 22 : 17,
                color: active ? accent : DriveColors.ice,
              ),
              if (label != null)
                Text(
                  label!,
                  style: const TextStyle(
                    fontSize: 10,
                    fontWeight: FontWeight.w600,
                  ),
                ),
            ],
          ),
        ),
      ),
    );
  }
}

class _CameraSurface extends StatefulWidget {
  const _CameraSurface({
    required this.commands,
    required this.resets,
    required this.enabled,
    required this.child,
  });

  final AutomaticInput commands;
  final ValueListenable<int> resets;
  final bool Function() enabled;
  final Widget child;

  @override
  State<_CameraSurface> createState() => _CameraSurfaceState();
}

class _CameraSurfaceState extends State<_CameraSurface> {
  double _origin = 0;

  @override
  Widget build(BuildContext context) => ControlSurface(
    key: const ValueKey('camera-swipe'),
    label: 'Camera pan. Drag left or right across the instruments.',
    excludeChildSemantics: false,
    resets: widget.resets,
    enabled: widget.enabled,
    onDown: (point, _) => _origin = point.dx,
    onMove: (point, _) =>
        widget.commands.pan(CameraPan.fromDrag(point.dx - _origin)),
    onEnd: (_) => widget.commands.pan(CameraPan.center),
    child: Stack(
      fit: StackFit.expand,
      children: [
        widget.child,
        ListenableBuilder(
          listenable: widget.commands,
          builder: (_, _) => switch (widget.commands.panDirection) {
            CameraPan.center => const SizedBox.shrink(),
            final direction => Align(
              alignment: direction == CameraPan.left
                  ? Alignment.centerLeft
                  : Alignment.centerRight,
              child: Icon(
                direction == CameraPan.left
                    ? Icons.chevron_left
                    : Icons.chevron_right,
                size: 21,
                color: DriveColors.blue,
              ),
            ),
          },
        ),
      ],
    ),
  );
}

class _Instruments extends StatelessWidget {
  const _Instruments({required this.frame});
  final TelemetryFrame frame;

  @override
  Widget build(BuildContext context) {
    final rawSpeed = frame.number('speed_mps');
    final rpm = frame.number('rpm');
    final fuel = frame.number('fuel_l');
    final capacity = frame.number('fuel_capacity_l');
    final fuelFraction = fuel == null || capacity == null || capacity <= 0
        ? null
        : (fuel / capacity).clamp(0.0, 1.0);
    final badge = switch (frame.status) {
      TelemetryStatus.live => 'LIVE',
      TelemetryStatus.paused => 'PAUSED',
      _ => 'NO TELEMETRY',
    };
    return DecoratedBox(
      decoration: BoxDecoration(
        borderRadius: BorderRadius.circular(10),
        border: Border.all(color: DriveColors.line),
        color: DriveColors.background,
      ),
      child: Padding(
        padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 4),
        child: Column(
          children: [
            Expanded(
              child: Row(
                children: [
                  Expanded(
                    flex: 4,
                    child: _Readout(
                      rawSpeed == null
                          ? '—'
                          : (rawSpeed.abs() * 3.6).round().toString(),
                      'km/h',
                      primary: true,
                    ),
                  ),
                  Expanded(
                    flex: 2,
                    child: _Readout(rpm?.round().toString() ?? '—', 'RPM'),
                  ),
                  Expanded(
                    flex: 2,
                    child: _Readout(
                      fuel == null ? '—' : '${fuel.round()} L',
                      'FUEL',
                    ),
                  ),
                ],
              ),
            ),
            if (fuelFraction != null)
              LinearProgressIndicator(
                value: fuelFraction,
                minHeight: 2,
                color: DriveColors.green,
                backgroundColor: DriveColors.line,
                semanticsLabel: 'Fuel remaining',
              ),
            FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                badge,
                style: TextStyle(
                  fontSize: 8,
                  letterSpacing: 1.2,
                  color: frame.status == TelemetryStatus.live
                      ? DriveColors.green
                      : DriveColors.muted,
                ),
              ),
            ),
          ],
        ),
      ),
    );
  }
}

class _Readout extends StatelessWidget {
  const _Readout(this.value, this.label, {this.primary = false});
  final String value, label;
  final bool primary;

  @override
  Widget build(BuildContext context) => Column(
    mainAxisAlignment: MainAxisAlignment.center,
    children: [
      Flexible(
        flex: 3,
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            value,
            style: TextStyle(
              fontSize: primary ? 36 : 22,
              fontWeight: FontWeight.w800,
              color: primary ? DriveColors.bright : DriveColors.ice,
            ),
          ),
        ),
      ),
      const SizedBox(height: 2),
      Flexible(
        child: FittedBox(
          fit: BoxFit.scaleDown,
          child: Text(
            label,
            style: const TextStyle(
              color: DriveColors.muted,
              fontSize: 9,
              letterSpacing: .7,
            ),
          ),
        ),
      ),
    ],
  );
}
