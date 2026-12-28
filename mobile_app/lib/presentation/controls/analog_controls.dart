import 'dart:math' as math;

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../../controller/controller_input.dart';
import '../design_system.dart';
import '../haptic_service.dart';
import 'control_surface.dart';

class AnalogPedal extends StatelessWidget {
  const AnalogPedal({
    required this.pedal,
    required this.value,
    required this.resets,
    required this.enabled,
    required this.onPosition,
    required this.onRelease,
    this.automotive = false,
    super.key,
  });

  final Pedal pedal;
  final double value;
  final bool automotive;
  final ValueListenable<int> resets;
  final bool Function() enabled;
  final ValueChanged<double> onPosition;
  final VoidCallback onRelease;

  @override
  Widget build(BuildContext context) {
    void move(Offset point, Size size) =>
        onPosition(1 - point.dy / size.height);
    final color = switch (pedal) {
      Pedal.accelerator => DriveColors.green,
      Pedal.brake => DriveColors.red,
      Pedal.clutch => DriveColors.blue,
    };
    return ControlSurface(
      label: '${pedal.label}, ${(value * 100).round()} percent',
      resets: resets,
      enabled: enabled,
      onDown: (point, size) {
        HapticScope.button(context);
        move(point, size);
      },
      onMove: move,
      onEnd: (_) => onRelease(),
      child: Stack(
        fit: StackFit.expand,
        children: [
          Align(
            alignment: Alignment.bottomCenter,
            child: TweenAnimationBuilder<double>(
              tween: Tween(end: value),
              duration: const Duration(milliseconds: 55),
              builder: (context, fill, _) => FractionallySizedBox(
                heightFactor: fill,
                widthFactor: 1,
                child: DecoratedBox(
                  decoration: BoxDecoration(
                    color: color.withValues(alpha: .18),
                    border: Border(top: BorderSide(color: color, width: 2)),
                  ),
                ),
              ),
            ),
          ),
          if (automotive)
            Padding(
              padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 8),
              child: Column(
                children: [
                  Text(
                    pedal == Pedal.accelerator ? 'GAS' : 'BRAKE',
                    maxLines: 1,
                    style: TextStyle(
                      color: color,
                      fontSize: 10,
                      fontWeight: FontWeight.w800,
                    ),
                  ),
                  const SizedBox(height: 7),
                  Expanded(
                    child: FractionallySizedBox(
                      widthFactor: pedal == Pedal.accelerator ? .70 : .90,
                      child: TweenAnimationBuilder<double>(
                        tween: Tween(end: value),
                        duration: const Duration(milliseconds: 50),
                        child: const CustomPaint(painter: _PedalPlate()),
                        builder: (_, travel, plate) => Transform.scale(
                          scaleY: 1 - travel * .10,
                          child: plate,
                        ),
                      ),
                    ),
                  ),
                  const SizedBox(height: 5),
                  Text(
                    '${(value * 100).round()}%',
                    style: TextStyle(color: color, fontSize: 11),
                  ),
                ],
              ),
            )
          else
            Center(
              child: Column(
                mainAxisSize: MainAxisSize.min,
                children: [
                  Text(
                    pedal.label,
                    maxLines: 1,
                    overflow: TextOverflow.ellipsis,
                  ),
                  Text(
                    '${(value * 100).round()}%',
                    style: TextStyle(color: color),
                  ),
                ],
              ),
            ),
        ],
      ),
    );
  }
}

class _PedalPlate extends CustomPainter {
  const _PedalPlate();

  @override
  void paint(Canvas canvas, Size size) {
    final rect = Offset.zero & size;
    final slab = RRect.fromRectAndRadius(
      rect.deflate(1),
      const Radius.circular(8),
    );
    canvas.drawRRect(
      slab,
      Paint()
        ..shader = const LinearGradient(
          begin: Alignment.topLeft,
          end: Alignment.bottomRight,
          colors: [
            Color(0xff78828b),
            Color(0xff313942),
            Color(0xff535e68),
            Color(0xff161c23),
          ],
        ).createShader(rect),
    );
    canvas.drawRRect(
      slab,
      Paint()
        ..style = PaintingStyle.stroke
        ..color = const Color(0xff77818c),
    );
    final grip = Paint()
      ..color = const Color(0xff12171c)
      ..strokeWidth = 3
      ..strokeCap = StrokeCap.round;
    for (var i = 1; i <= 7; i++) {
      final y = size.height * i / 8;
      canvas.drawLine(
        Offset(size.width * .20, y),
        Offset(size.width * .80, y),
        grip,
      );
    }
  }

  @override
  bool shouldRepaint(_PedalPlate oldDelegate) => false;
}

Offset _fromCenter(Offset point, Size size) =>
    (point - size.center(Offset.zero)) / (size.shortestSide * .5);

class VirtualSteeringWheel extends StatelessWidget {
  const VirtualSteeringWheel({
    required this.position,
    required this.value,
    required this.resets,
    required this.enabled,
    required this.onStart,
    required this.onTurn,
    required this.onEnd,
    this.automotive = false,
    this.lockRadians = ControllerInput.wheelTravel,
    super.key,
  });

  final double position, value;
  final double lockRadians;
  final bool automotive;
  final ValueListenable<int> resets;
  final bool Function() enabled;
  final ValueChanged<Offset> onStart, onTurn;
  final ValueChanged<ControlRelease> onEnd;

  @override
  Widget build(BuildContext context) => ControlSurface(
    label: 'Steering wheel',
    resets: resets,
    enabled: enabled,
    onDown: (point, size) {
      HapticScope.button(context);
      onStart(_fromCenter(point, size));
    },
    onMove: (point, size) => onTurn(_fromCenter(point, size)),
    onEnd: onEnd,
    child: Stack(
      fit: StackFit.expand,
      children: [
        Padding(
          padding: const EdgeInsets.all(12),
          child: Center(
            child: AspectRatio(
              aspectRatio: 1,
              child: TweenAnimationBuilder<double>(
                tween: Tween(end: position * lockRadians),
                duration: const Duration(milliseconds: 65),
                builder: (context, angle, child) =>
                    Transform.rotate(angle: angle, child: child),
                child: CustomPaint(painter: _WheelPainter(automotive)),
              ),
            ),
          ),
        ),
        if (!automotive) Center(child: Text(value.toStringAsFixed(2))),
      ],
    ),
  );
}

class _WheelPainter extends CustomPainter {
  const _WheelPainter(this.automotive);
  final bool automotive;

  @override
  void paint(Canvas canvas, Size size) {
    final center = size.center(Offset.zero);
    final radius = size.shortestSide * .43;
    if (automotive) {
      _paintCabWheel(canvas, center, radius);
      return;
    }
    final paint = Paint()..strokeCap = StrokeCap.round;
    paint.color = DriveColors.raised;
    canvas.drawCircle(center, radius, paint);
    paint
      ..style = PaintingStyle.stroke
      ..color = DriveColors.line
      ..strokeWidth = radius * .20;
    canvas.drawCircle(center, radius * .90, paint);
    for (final angle in [math.pi, 0.0, math.pi / 2]) {
      final direction = Offset(math.cos(angle), math.sin(angle));
      canvas.drawLine(
        center + direction * radius * .34,
        center + direction * radius * .81,
        paint,
      );
    }
    paint
      ..style = PaintingStyle.fill
      ..color = DriveColors.background;
    canvas.drawCircle(center, radius * .39, paint);
    paint.color = DriveColors.blue;
    canvas.drawRRect(
      RRect.fromRectAndRadius(
        Rect.fromCenter(
          center: center.translate(0, -radius * .89),
          width: radius * .24,
          height: radius * .085,
        ),
        const Radius.circular(3),
      ),
      paint,
    );
  }

  void _paintCabWheel(Canvas canvas, Offset center, double radius) {
    final paint = Paint()..strokeCap = StrokeCap.round;
    final circle = Rect.fromCircle(center: center, radius: radius);
    paint.shader = const LinearGradient(
      begin: Alignment.topLeft,
      end: Alignment.bottomRight,
      colors: [Color(0xff5f6c78), Color(0xff171d24), Color(0xff36434f)],
    ).createShader(circle);
    for (final spoke in [
      const Offset(-1, -.10),
      const Offset(1, -.10),
      const Offset(0, 1),
    ]) {
      final end = center + spoke * (radius * .86);
      final normal = Offset(-spoke.dy, spoke.dx);
      canvas.drawPath(
        Path()
          ..moveTo(
            center.dx + normal.dx * radius * .23,
            center.dy + normal.dy * radius * .23,
          )
          ..lineTo(
            end.dx + normal.dx * radius * .085,
            end.dy + normal.dy * radius * .085,
          )
          ..lineTo(
            end.dx - normal.dx * radius * .085,
            end.dy - normal.dy * radius * .085,
          )
          ..lineTo(
            center.dx - normal.dx * radius * .23,
            center.dy - normal.dy * radius * .23,
          )
          ..close(),
        paint,
      );
    }
    paint
      ..shader = const RadialGradient(
        colors: [
          Color(0xff1b2028),
          Color(0xff14181e),
          Color(0xff414b56),
          Color(0xff11151a),
        ],
        stops: [.72, .80, .91, 1],
      ).createShader(circle)
      ..style = PaintingStyle.stroke
      ..strokeWidth = radius * .20;
    canvas.drawCircle(center, radius * .89, paint);
    paint
      ..shader = null
      ..strokeWidth = 1
      ..color = const Color(0xff677785);
    canvas.drawCircle(center, radius * .78, paint);
    canvas.drawCircle(center, radius * .985, paint);
    paint
      ..style = PaintingStyle.fill
      ..color = const Color(0xff10161d);
    canvas.drawCircle(center, radius * .34, paint);
    paint
      ..strokeWidth = radius * .06
      ..color = DriveColors.blue;
    canvas.drawLine(
      center.translate(-radius * .08, -radius * .88),
      center.translate(radius * .08, -radius * .88),
      paint,
    );
  }

  @override
  bool shouldRepaint(_WheelPainter oldDelegate) =>
      automotive != oldDelegate.automotive;
}

class VirtualJoystick extends StatelessWidget {
  const VirtualJoystick({
    required this.position,
    required this.resets,
    required this.enabled,
    required this.onPosition,
    required this.onEnd,
    super.key,
  });

  /// Positive X is right. Positive Y is forward.
  final Offset position;
  final ValueListenable<int> resets;
  final bool Function() enabled;
  final ValueChanged<Offset> onPosition;
  final ValueChanged<ControlRelease> onEnd;

  @override
  Widget build(BuildContext context) {
    void move(Offset point, Size size) {
      final vector = _fromCenter(point, size) / .70;
      onPosition(Offset(vector.dx, -vector.dy));
    }

    return ControlSurface(
      label: 'Steering joystick',
      resets: resets,
      enabled: enabled,
      onDown: (point, size) {
        HapticScope.button(context);
        move(point, size);
      },
      onMove: move,
      onEnd: onEnd,
      child: LayoutBuilder(
        builder: (context, constraints) {
          final radius = constraints.biggest.shortestSide * .35;
          return Stack(
            fit: StackFit.expand,
            children: [
              Center(
                child: Container(
                  width: radius * 2,
                  height: radius * 2,
                  decoration: BoxDecoration(
                    shape: BoxShape.circle,
                    color: DriveColors.raised,
                    border: Border.all(color: DriveColors.line, width: 2),
                  ),
                ),
              ),
              Center(
                child: TweenAnimationBuilder<Offset>(
                  tween: Tween(end: position),
                  duration: const Duration(milliseconds: 55),
                  builder: (context, current, child) => Transform.translate(
                    offset: Offset(current.dx, -current.dy) * radius,
                    child: child,
                  ),
                  child: Container(
                    width: radius * .48,
                    height: radius * .48,
                    decoration: BoxDecoration(
                      color: DriveColors.electric,
                      shape: BoxShape.circle,
                      border: Border.all(color: DriveColors.ice, width: 2),
                    ),
                  ),
                ),
              ),
            ],
          );
        },
      ),
    );
  }
}
