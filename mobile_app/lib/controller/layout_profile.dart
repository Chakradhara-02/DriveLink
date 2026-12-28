import 'dart:convert';
import 'dart:math' as math;

import 'controller_input.dart';
import 'steering_response.dart';

enum LayoutControl {
  steering('Steering'),
  clutch('Clutch', pedal: Pedal.clutch),
  brake('Brake', pedal: Pedal.brake),
  accelerator('Accelerator', pedal: Pedal.accelerator),
  gears('Gear shifter'),
  horn('Horn', button: DriveButton.horn),
  leftSignal('Left signal', button: DriveButton.leftIndicator),
  rightSignal('Right signal', button: DriveButton.rightIndicator),
  headlights('Lights', button: DriveButton.headlights),
  parkingBrake('Parking brake', button: DriveButton.parkingBrake),
  cruise('Cruise', button: DriveButton.cruiseControl),
  camera('Camera', button: DriveButton.camera);

  const LayoutControl(this.label, {this.pedal, this.button});
  final String label;
  final Pedal? pedal;
  final DriveButton? button;
}

class ControlPlacement {
  const ControlPlacement(
    this.kind,
    this.x,
    this.y,
    this.width,
    this.height, {
    this.opacity = 1,
    this.color,
  });

  static const minimumSide = .075;
  final LayoutControl kind;
  final double x, y, width, height, opacity;
  final int? color;

  ControlPlacement move(double dx, double dy) => ControlPlacement(
    kind,
    (x + dx).clamp(0.0, 1 - width),
    (y + dy).clamp(0.0, 1 - height),
    width,
    height,
    opacity: opacity,
    color: color,
  );

  ControlPlacement resize(double dx, double dy) => ControlPlacement(
    kind,
    x,
    y,
    (width + dx).clamp(minimumSide, math.max(minimumSide, 1 - x)),
    (height + dy).clamp(minimumSide, math.max(minimumSide, 1 - y)),
    opacity: opacity,
    color: color,
  );

  ControlPlacement style({required double opacity, required int? color}) =>
      ControlPlacement(
        kind,
        x,
        y,
        width,
        height,
        opacity: opacity,
        color: color,
      );

  bool overlaps(ControlPlacement other) {
    const tolerance = .000001;
    return x + tolerance < other.x + other.width &&
        other.x + tolerance < x + width &&
        y + tolerance < other.y + other.height &&
        other.y + tolerance < y + height;
  }

  void validate() {
    _bounded(x, 0, 1, 'Control position');
    _bounded(y, 0, 1, 'Control position');
    _bounded(width, minimumSide, 1, 'Control width');
    _bounded(height, minimumSide, 1, 'Control height');
    _bounded(opacity, .2, 1, 'Control opacity');
    if (x + width > 1.000001 || y + height > 1.000001) {
      throw const FormatException('A control extends beyond the cockpit.');
    }
    if (color != null && (color! < 0 || color! > 0xffffff)) {
      throw const FormatException('Control color must be a 24-bit RGB value.');
    }
  }

  Map<String, Object?> toJson() => {
    'kind': kind.name,
    'x': x,
    'y': y,
    'width': width,
    'height': height,
    'opacity': opacity,
    'color': color,
  };

  factory ControlPlacement.fromJson(Object? value) {
    final json = _object(value, 'Control');
    final color = json['color'];
    if (color != null && color is! int) {
      throw const FormatException('Invalid control color.');
    }
    return ControlPlacement(
      _enum(LayoutControl.values, json['kind']),
      _number(json['x']),
      _number(json['y']),
      _number(json['width']),
      _number(json['height']),
      opacity: _number(json['opacity']),
      color: color as int?,
    );
  }
}

class LayoutMapping {
  LayoutMapping(Map<String, String?> axes, Map<String, int> buttons)
    : axes = Map.unmodifiable(axes),
      buttons = Map.unmodifiable(buttons) {
    if (axes.length != axisInputs.length ||
        !axes.keys.every(axisInputs.contains) ||
        buttons.length != buttonInputs.length ||
        !buttons.keys.every(buttonInputs.contains) ||
        axes.values.any(
          (axis) => axis != null && !availableAxes.contains(axis),
        ) ||
        buttons.values.any((button) => button < 0 || button > 128)) {
      throw const FormatException('Invalid vJoy axis or button mapping.');
    }
    final usedAxes = axes.values.nonNulls.toList();
    final usedButtons = buttons.values.where((button) => button != 0).toList();
    if (usedAxes.toSet().length != usedAxes.length ||
        usedButtons.toSet().length != usedButtons.length) {
      throw const FormatException(
        'Each enabled vJoy axis and button needs a unique assignment.',
      );
    }
  }

  static const axisInputs = ['steering', 'accelerator', 'brake', 'clutch'];
  static const availableAxes = [
    'X',
    'Y',
    'Z',
    'Rx',
    'Ry',
    'Rz',
    'Slider',
    'Dial',
    'Wheel',
    'Accelerator',
    'Brake',
    'Clutch',
    'Steering',
    'Aileron',
    'Rudder',
    'Throttle',
  ];
  static final buttonInputs = [
    'gear_down',
    'gear_up',
    ...DriveButton.values.map((button) => button.wireName),
  ];
  static final defaults = LayoutMapping(
    Map.fromIterables(axisInputs, ['X', 'Y', 'Z', 'Rz']),
    {for (var i = 0; i < buttonInputs.length; i++) buttonInputs[i]: i + 1},
  );

  final Map<String, String?> axes;
  final Map<String, int> buttons;

  Map<String, Object> toJson() => {'axes': axes, 'buttons': buttons};

  factory LayoutMapping.fromJson(Object? raw) {
    final json = _object(raw, 'vJoy mapping');
    final axes = _object(json['axes'], 'Axes');
    final buttons = _object(json['buttons'], 'Buttons');
    if (axes.values.any((axis) => axis != null && axis is! String) ||
        buttons.values.any((button) => button is! int)) {
      throw const FormatException('Invalid vJoy assignment.');
    }
    return LayoutMapping(
      axes.cast<String, String?>(),
      buttons.cast<String, int>(),
    );
  }
}

class LayoutProfile {
  LayoutProfile({
    required this.name,
    required this.mode,
    required List<ControlPlacement> controls,
    this.steering = touchResponse,
    Map<Pedal, InputResponse> pedals = const {},
    this.mapping,
    this.autoCenter = true,
  }) : controls = List.unmodifiable(controls),
       pedals = Map.unmodifiable(pedals) {
    validate();
  }

  static const version = 1;
  final String name;
  final DriveMode mode;
  final List<ControlPlacement> controls;
  final InputResponse steering;
  final Map<Pedal, InputResponse> pedals;
  final LayoutMapping? mapping;
  final bool autoCenter;

  void validate() {
    if (name.isEmpty ||
        name != name.trim() ||
        name.length > 40 ||
        RegExp(r'[\x00-\x1f\x7f]').hasMatch(name)) {
      throw const FormatException(
        'Use a profile name of 1–40 printable characters.',
      );
    }
    if (controls.isEmpty || controls.length > LayoutControl.values.length) {
      throw const FormatException('Keep at least one control on the layout.');
    }
    final used = <LayoutControl>{};
    for (var i = 0; i < controls.length; i++) {
      final control = controls[i];
      control.validate();
      if (!used.add(control.kind)) {
        throw const FormatException('Each control can only be added once.');
      }
      if (controls.take(i).any(control.overlaps)) {
        throw const FormatException(
          'Move overlapping controls apart before saving.',
        );
      }
    }
    for (final response in [steering, ...pedals.values]) {
      _bounded(response.sensitivity, .5, 2, 'Sensitivity');
      _bounded(response.deadZone, 0, .4, 'Dead zone');
    }
  }

  Map<String, Object?> toJson() => {
    'version': version,
    'name': name,
    'mode': mode.name,
    'auto_center': autoCenter,
    'controls': controls.map((control) => control.toJson()).toList(),
    'steering': _responseJson(steering),
    'pedals': {
      for (final entry in pedals.entries)
        entry.key.name: _responseJson(entry.value),
    },
    'vjoy': mapping?.toJson(),
  };

  String encode() => const JsonEncoder.withIndent('  ').convert(toJson());

  factory LayoutProfile.decode(String text) {
    if (text.length > 16000) {
      throw const FormatException('Controller profile is too large.');
    }
    return LayoutProfile.fromJson(jsonDecode(text));
  }

  factory LayoutProfile.fromJson(Object? raw) {
    final json = _object(raw, 'Profile');
    final name = json['name'];
    final controls = json['controls'];
    final autoCenter = json['auto_center'];
    if (json['version'] != version ||
        name is! String ||
        controls is! List ||
        autoCenter is! bool) {
      throw const FormatException(
        'Unsupported or malformed controller profile.',
      );
    }
    final pedals = _object(json['pedals'], 'Pedal responses');
    return LayoutProfile(
      name: name,
      mode: _enum(DriveMode.values, json['mode']),
      controls: controls.map(ControlPlacement.fromJson).toList(),
      autoCenter: autoCenter,
      steering: _readResponse(json['steering']),
      pedals: {
        for (final entry in pedals.entries)
          _enum(Pedal.values, entry.key): _readResponse(entry.value),
      },
      mapping: json['vjoy'] == null
          ? null
          : LayoutMapping.fromJson(json['vjoy']),
    );
  }
}

Map<String, Object> _responseJson(InputResponse response) => {
  'sensitivity': response.sensitivity,
  'dead_zone': response.deadZone,
  'curve': response.curve.name,
};

InputResponse _readResponse(Object? raw) {
  final json = _object(raw, 'Response');
  return (
    sensitivity: _number(json['sensitivity']),
    deadZone: _number(json['dead_zone']),
    curve: _enum(SteeringCurve.values, json['curve']),
  );
}

Map<String, dynamic> _object(Object? value, String label) {
  if (value is! Map<String, dynamic>) {
    throw FormatException('$label must be a JSON object.');
  }
  return value;
}

T _enum<T extends Enum>(List<T> values, Object? name) => values.firstWhere(
  (value) => value.name == name,
  orElse: () => throw FormatException('Unsupported choice: $name.'),
);

double _number(Object? value) {
  if (value is! num || !value.isFinite) {
    throw const FormatException('Expected a finite number.');
  }
  return value.toDouble();
}

void _bounded(double value, double min, double max, String field) {
  if (!value.isFinite || value < min || value > max) {
    throw FormatException('$field is out of range.');
  }
}

final builtInLayouts = List<LayoutProfile>.unmodifiable([
  LayoutProfile(
    name: 'Truck simulator',
    mode: DriveMode.wheel,
    controls: [
      const ControlPlacement(LayoutControl.steering, .02, .03, .47, .73),
      const ControlPlacement(LayoutControl.gears, .51, .03, .09, .73),
      for (final (i, kind) in [
        LayoutControl.clutch,
        LayoutControl.brake,
        LayoutControl.accelerator,
      ].indexed)
        ControlPlacement(kind, .62 + i * .12, .03, .11, .73),
      for (final (i, kind) in [
        LayoutControl.horn,
        LayoutControl.leftSignal,
        LayoutControl.rightSignal,
        LayoutControl.headlights,
        LayoutControl.parkingBrake,
        LayoutControl.cruise,
        LayoutControl.camera,
      ].indexed)
        ControlPlacement(kind, .02 + i * .139, .80, .13, .17),
    ],
  ),
  LayoutProfile(
    name: 'Racing simulator',
    mode: DriveMode.wheel,
    steering: (sensitivity: 1.2, deadZone: .03, curve: SteeringCurve.linear),
    pedals: const {
      Pedal.accelerator: (
        sensitivity: 1,
        deadZone: .02,
        curve: SteeringCurve.progressive,
      ),
    },
    controls: const [
      ControlPlacement(LayoutControl.steering, .02, .03, .52, .74),
      ControlPlacement(
        LayoutControl.brake,
        .57,
        .03,
        .19,
        .74,
        color: 0xf78087,
      ),
      ControlPlacement(
        LayoutControl.accelerator,
        .78,
        .03,
        .20,
        .74,
        color: 0x6fe3b4,
      ),
      ControlPlacement(LayoutControl.gears, .02, .81, .52, .16),
      ControlPlacement(LayoutControl.parkingBrake, .57, .81, .19, .16),
      ControlPlacement(LayoutControl.camera, .78, .81, .20, .16),
    ],
  ),
  LayoutProfile(
    name: 'Generic gamepad',
    mode: DriveMode.joystick,
    steering: (sensitivity: 1, deadZone: .10, curve: SteeringCurve.linear),
    controls: const [
      ControlPlacement(LayoutControl.steering, .02, .10, .43, .80),
      ControlPlacement(LayoutControl.gears, .49, .08, .49, .26),
      ControlPlacement(LayoutControl.horn, .49, .39, .23, .24),
      ControlPlacement(LayoutControl.camera, .75, .39, .23, .24),
      ControlPlacement(LayoutControl.headlights, .49, .68, .23, .24),
      ControlPlacement(LayoutControl.parkingBrake, .75, .68, .23, .24),
    ],
  ),
]);
