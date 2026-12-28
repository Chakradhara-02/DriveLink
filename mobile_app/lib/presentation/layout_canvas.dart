import 'package:material_ui/material_ui.dart';

import '../controller/layout_profile.dart';

class LayoutCanvas extends StatelessWidget {
  const LayoutCanvas({
    required this.controls,
    required this.buildControl,
    super.key,
  });

  final List<ControlPlacement> controls;
  final Widget Function(ControlPlacement, Size) buildControl;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (context, constraints) {
      final size = constraints.biggest;
      return Stack(
        clipBehavior: Clip.hardEdge,
        fit: StackFit.expand,
        children: [
          for (final control in controls)
            Positioned(
              key: ValueKey(control.kind),
              left: control.x * size.width,
              top: control.y * size.height,
              width: control.width * size.width,
              height: control.height * size.height,
              child: buildControl(control, size),
            ),
        ],
      );
    },
  );
}
