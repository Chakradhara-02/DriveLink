import 'package:flutter/foundation.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:material_ui/material_ui.dart';

import '../controller/automatic_input.dart';
import '../network/telemetry_link.dart';
import 'controls/control_surface.dart';
import 'design_system.dart';
import 'haptic_service.dart';

class RangeLever extends StatefulWidget {
  const RangeLever({
    required this.commands,
    required this.resets,
    required this.enabled,
    required this.telemetry,
    required this.brake,
    required this.interlock,
    super.key,
  });

  final AutomaticInput commands;
  final ValueListenable<int> resets;
  final bool Function() enabled;
  final ValueListenable<TelemetryFrame> telemetry;
  final double Function() brake;
  final bool interlock;

  @override
  State<RangeLever> createState() => _RangeLeverState();
}

class _RangeLeverState extends State<RangeLever> {
  DriveRange? _preview;
  bool _brakeRequired = false;
  DriveRange? _confirmed;
  int? _gear;

  @override
  void initState() {
    super.initState();
    _readGear();
    widget.telemetry.addListener(_readGear);
    widget.resets.addListener(_resetGesture);
  }

  void _readGear() {
    final frame = widget.telemetry.value;
    final raw = frame.status == TelemetryStatus.live
        ? frame.number('displayed_gear') ?? frame.number('gear')
        : null;
    final confirmed = DriveRange.fromGear(raw);
    final gear = confirmed == null ? null : raw!.toInt();
    widget.commands.confirmRange(confirmed);
    if (gear == _gear) return;
    setState(() {
      _gear = gear;
      _confirmed = confirmed;
    });
  }

  void _resetGesture() => setState(() {
    _preview = null;
    _brakeRequired = false;
  });

  @override
  void dispose() {
    widget.telemetry.removeListener(_readGear);
    widget.resets.removeListener(_resetGesture);
    super.dispose();
  }

  void _track(double y, double height) {
    final next = DriveRange.detent((y / height).clamp(0.0, 1.0));
    if (next == _preview) return;
    HapticScope.button(context);
    setState(() {
      _preview = next;
      _brakeRequired = false;
    });
  }

  void _commit(DriveRange range) {
    if (!widget.enabled()) return;
    final result = widget.commands.select(
      range,
      interlock: widget.interlock,
      brake: widget.brake(),
      confirmed: _confirmed,
    );
    if (result == ShiftResult.sent) {
      HapticScope.of(context)?.localGear();
    } else if (result == ShiftResult.brakeRequired) {
      HapticScope.button(context);
    }
    setState(() {
      _preview = null;
      _brakeRequired = result == ShiftResult.brakeRequired;
    });
  }

  @override
  Widget build(BuildContext context) => ListenableBuilder(
    listenable: widget.commands,
    builder: (_, _) {
      final selected = _preview ?? widget.commands.leverPosition(_confirmed);
      return Column(
        children: [
          Expanded(
            child: ControlSurface(
              label: 'Automatic shift lever',
              resets: widget.resets,
              enabled: widget.enabled,
              onDown: (point, size) => _track(point.dy, size.height),
              onMove: (point, size) => _track(point.dy, size.height),
              onEnd: (release) {
                final selected = _preview;
                if (release == ControlRelease.cancel || selected == null) {
                  _resetGesture();
                } else {
                  _commit(selected);
                }
              },
              semanticActions: {
                for (final range in DriveRange.values)
                  CustomSemanticsAction(label: 'Select ${range.name}'): () =>
                      _commit(range),
              },
              child: Stack(
                fit: StackFit.expand,
                children: [
                  Align(
                    alignment: Alignment.centerRight,
                    child: Container(
                      width: 10,
                      margin: const EdgeInsets.fromLTRB(0, 8, 6, 8),
                      decoration: BoxDecoration(
                        color: DriveColors.background,
                        borderRadius: BorderRadius.circular(6),
                      ),
                    ),
                  ),
                  Column(
                    children: [
                      for (final range in DriveRange.values)
                        Expanded(
                          child: Center(
                            key: ValueKey(range),
                            child: Text(
                              range.label,
                              style: TextStyle(
                                fontWeight: FontWeight.w900,
                                color: range == selected
                                    ? DriveColors.blue
                                    : DriveColors.muted,
                              ),
                            ),
                          ),
                        ),
                    ],
                  ),
                  FractionallySizedBox(
                    widthFactor: 1,
                    heightFactor: 1,
                    child: Padding(
                      padding: const EdgeInsets.only(right: 4),
                      child: AnimatedAlign(
                        duration: const Duration(milliseconds: 140),
                        curve: Curves.easeOutCubic,
                        alignment: Alignment(1, switch (selected) {
                          DriveRange.drive => -.71,
                          DriveRange.reverse => .71,
                          _ => 0,
                        }),
                        child: Container(
                          width: 14,
                          height: 21,
                          decoration: BoxDecoration(
                            borderRadius: BorderRadius.circular(4),
                            border: Border.all(
                              color: selected == null
                                  ? DriveColors.line
                                  : DriveColors.blue,
                            ),
                            gradient: const LinearGradient(
                              colors: [Color(0xff728393), Color(0xff273747)],
                            ),
                          ),
                        ),
                      ),
                    ),
                  ),
                ],
              ),
            ),
          ),
          SizedBox(
            height: 18,
            child: FittedBox(
              fit: BoxFit.scaleDown,
              child: Text(
                _brakeRequired
                    ? 'BRAKE'
                    : switch (_confirmed) {
                        DriveRange.drive => 'ETS2 D$_gear',
                        DriveRange.reverse => 'ETS2 R${_gear!.abs()}',
                        DriveRange.neutral => 'ETS2 N',
                        null => 'ETS2 —',
                      },
                style: TextStyle(
                  fontSize: 9,
                  color: _brakeRequired ? DriveColors.amber : DriveColors.muted,
                ),
              ),
            ),
          ),
        ],
      );
    },
  );
}
