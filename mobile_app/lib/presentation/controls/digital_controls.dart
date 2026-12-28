import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:material_ui/material_ui.dart';

import '../../controller/controller_input.dart';
import '../design_system.dart';
import '../haptic_service.dart';
import 'control_surface.dart';

class ToggleDrivingButton extends StatelessWidget {
  const ToggleDrivingButton({
    required this.label,
    required this.selected,
    required this.resets,
    required this.enabled,
    required this.onToggle,
    super.key,
  });

  final String label;
  final bool selected;
  final ValueListenable<int> resets;
  final bool Function() enabled;
  final VoidCallback onToggle;

  @override
  Widget build(BuildContext context) {
    void activate() {
      if (!enabled()) return;
      HapticScope.button(context);
      onToggle();
    }

    return ControlSurface(
      label: label,
      resets: resets,
      enabled: enabled,
      onDown: (_, _) {},
      onEnd: (release) {
        if (release == ControlRelease.tap) activate();
      },
      semanticTap: activate,
      toggled: selected,
      child: _ButtonFace(label: label, active: selected),
    );
  }
}

class MomentaryDrivingButton extends StatelessWidget {
  const MomentaryDrivingButton({
    required this.label,
    required this.pressed,
    required this.resets,
    required this.enabled,
    required this.onHold,
    super.key,
  });

  final String label;
  final bool pressed;
  final ValueListenable<int> resets;
  final bool Function() enabled;
  final ValueChanged<bool> onHold;

  @override
  Widget build(BuildContext context) {
    void press() {
      if (!enabled()) return;
      HapticScope.button(context);
      onHold(true);
    }

    void release() => onHold(false);
    return ControlSurface(
      label: label,
      resets: resets,
      enabled: enabled,
      onDown: (_, _) => press(),
      onEnd: (_) => release(),
      semanticActions: pressed
          ? {const CustomSemanticsAction(label: 'Release'): release}
          : {const CustomSemanticsAction(label: 'Press'): press},
      child: _ButtonFace(label: label, active: pressed),
    );
  }
}

class GearShifter extends StatelessWidget {
  const GearShifter({
    required this.axis,
    required this.resets,
    required this.enabled,
    required this.onShift,
    super.key,
  });

  final Axis axis;
  final ValueListenable<int> resets;
  final bool Function() enabled;
  final ValueChanged<GearShift> onShift;

  @override
  Widget build(BuildContext context) => Flex(
    direction: axis,
    children: [
      Expanded(child: _step(context, GearShift.up, 'Gear up', '+')),
      SizedBox(
        width: axis == Axis.horizontal ? 6 : 0,
        height: axis == Axis.vertical ? 6 : 0,
      ),
      Expanded(child: _step(context, GearShift.down, 'Gear down', '−')),
    ],
  );

  Widget _step(
    BuildContext context,
    GearShift shift,
    String label,
    String symbol,
  ) {
    void commit() {
      if (!enabled()) return;
      HapticScope.of(context)?.localGear();
      onShift(shift);
    }

    return ControlSurface(
      key: ValueKey(shift),
      label: label,
      resets: resets,
      enabled: enabled,
      onDown: (_, _) {},
      onEnd: (release) {
        if (release == ControlRelease.tap) commit();
      },
      semanticTap: commit,
      child: _ButtonFace(label: symbol, active: false, gear: true),
    );
  }
}

class _ButtonFace extends StatelessWidget {
  const _ButtonFace({
    required this.label,
    required this.active,
    this.gear = false,
  });

  final String label;
  final bool active, gear;

  @override
  Widget build(BuildContext context) => AnimatedContainer(
    duration: const Duration(milliseconds: 85),
    color: active ? const Color(0xFF294A84) : Colors.transparent,
    alignment: Alignment.center,
    padding: const EdgeInsets.symmetric(horizontal: 4),
    child: Text(
      label,
      textAlign: TextAlign.center,
      maxLines: 2,
      overflow: TextOverflow.ellipsis,
      style: TextStyle(
        color: active ? DriveColors.ice : DriveColors.bright,
        fontWeight: FontWeight.w700,
        fontSize: gear ? 24 : 12,
      ),
    ),
  );
}
