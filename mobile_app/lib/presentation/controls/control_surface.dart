import 'package:flutter/foundation.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/semantics.dart' show CustomSemanticsAction;
import 'package:material_ui/material_ui.dart';

import '../design_system.dart';

enum ControlRelease { tap, release, cancel }

/// Captures one pointer for this control. A different surface can own another
/// pointer at the same time, including when both pointers move off their bounds.
class ControlSurface extends StatefulWidget {
  const ControlSurface({
    required this.label,
    required this.resets,
    required this.enabled,
    required this.onDown,
    required this.onEnd,
    required this.child,
    this.onMove,
    this.semanticTap,
    this.semanticActions,
    this.toggled,
    this.excludeChildSemantics = true,
    super.key,
  });

  final String label;
  final ValueListenable<int> resets;
  final bool Function() enabled;
  final void Function(Offset, Size) onDown;
  final void Function(Offset, Size)? onMove;
  final ValueChanged<ControlRelease> onEnd;
  final VoidCallback? semanticTap;
  final Map<CustomSemanticsAction, VoidCallback>? semanticActions;
  final bool? toggled;
  final bool excludeChildSemantics;
  final Widget child;

  @override
  State<ControlSurface> createState() => _ControlSurfaceState();
}

class _ControlSurfaceState extends State<ControlSurface> {
  int? _pointer;
  int? _epoch;
  Offset _origin = Offset.zero;
  bool _tap = false;

  // Compare the live epoch, including between a lifecycle callback and rebuild.
  bool _owns(PointerEvent event) =>
      _pointer == event.pointer && _epoch == widget.resets.value;

  void _down(PointerDownEvent event, Size size) {
    if (!widget.enabled() ||
        (event.buttons & kPrimaryButton) == 0 ||
        (_pointer != null && _epoch == widget.resets.value) ||
        size.isEmpty) {
      return;
    }
    _pointer = event.pointer;
    _epoch = widget.resets.value;
    _origin = event.localPosition;
    _tap = true;
    widget.onDown(event.localPosition, size);
  }

  void _move(PointerMoveEvent event, Size size) {
    if (!_owns(event) || !widget.enabled()) return;
    _tap =
        _tap &&
        (event.localPosition - _origin).distance <= kTouchSlop &&
        (Offset.zero & size).contains(event.localPosition);
    widget.onMove?.call(event.localPosition, size);
  }

  void _end(PointerEvent event, Size size) {
    if (!_owns(event)) return;
    _pointer = null;
    if (event is PointerCancelEvent || !widget.enabled()) {
      widget.onEnd(ControlRelease.cancel);
    } else {
      final tapped =
          _tap &&
          (event.localPosition - _origin).distance <= kTouchSlop &&
          (Offset.zero & size).contains(event.localPosition);
      widget.onEnd(tapped ? ControlRelease.tap : ControlRelease.release);
    }
  }

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final size = constraints.biggest;
      return Semantics(
        label: widget.label,
        excludeSemantics: widget.excludeChildSemantics,
        button: widget.semanticTap != null || widget.semanticActions != null,
        onTap: widget.semanticTap,
        toggled: widget.toggled,
        customSemanticsActions: widget.semanticActions,
        child: Listener(
          behavior: HitTestBehavior.opaque,
          onPointerDown: (event) => _down(event, size),
          onPointerMove: (event) => _move(event, size),
          onPointerUp: (event) => _end(event, size),
          onPointerCancel: (event) => _end(event, size),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(12),
            child: Panel(padding: EdgeInsets.zero, child: widget.child),
          ),
        ),
      );
    },
  );
}
