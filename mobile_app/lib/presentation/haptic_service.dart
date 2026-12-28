import 'dart:async';
import 'dart:io';

import 'package:flutter/services.dart';
import 'package:material_ui/material_ui.dart';

import '../controller/telemetry_events.dart';
import '../network/telemetry_link.dart';

typedef _Pattern = ({
  int priority,
  int cooldown,
  List<int> times,
  List<int> levels,
});
const Map<HapticEffect, _Pattern> _patterns = {
  HapticEffect.button: (priority: 1, cooldown: 45, times: [18], levels: [78]),
  HapticEffect.gear: (
    priority: 4,
    cooldown: 170,
    times: [26, 16, 27],
    levels: [160, 0, 225],
  ),
  HapticEffect.engineStart: (
    priority: 5,
    cooldown: 800,
    times: [34, 36, 52, 28, 66],
    levels: [85, 0, 147, 0, 113],
  ),
  HapticEffect.engineStop: (
    priority: 5,
    cooldown: 800,
    times: [48, 22, 42],
    levels: [130, 0, 62],
  ),
  HapticEffect.collision: (
    priority: 8,
    cooldown: 650,
    times: [96, 38, 60],
    levels: [255, 0, 190],
  ),
  HapticEffect.hardBrake: (
    priority: 6,
    cooldown: 700,
    times: [48, 40, 48],
    levels: [140, 0, 115],
  ),
  HapticEffect.roughRoad: (
    priority: 2,
    cooldown: 850,
    times: [22, 27, 16],
    levels: [65, 0, 50],
  ),
  HapticEffect.rpm: (priority: 2, cooldown: 1500, times: [40], levels: [60]),
  HapticEffect.connectionLost: (
    priority: 9,
    cooldown: 2500,
    times: [95, 95, 95],
    levels: [210, 0, 210],
  ),
};

class HapticService {
  static const _channel = MethodChannel('drivelink/haptics');
  final _clock = Stopwatch()..start();
  final _last = <HapticEffect, int>{};
  final disabled = {HapticEffect.roughRoad, HapticEffect.rpm};
  double intensity = .7;
  bool available = false, amplitude = false, active = true;
  bool confirmedGear = false;
  int _priority = 0, _until = 0;

  Future<void> initialize() async {
    if (!Platform.isAndroid) return;
    try {
      final state = await _channel.invokeMapMethod<String, bool>(
        'capabilities',
      );
      available = state?['available'] ?? false;
      amplitude = state?['amplitude'] ?? false;
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }

  void localGear() =>
      play(confirmedGear ? HapticEffect.button : HapticEffect.gear);

  void observe(
    TelemetryEvents events,
    TelemetryFrame frame, {
    required bool enabled,
  }) {
    if (!enabled) return;
    HapticEvent? best;
    events.observe(frame, _clock.elapsedMilliseconds.toDouble(), (event) {
      if (disabled.contains(event.effect)) return;
      if (best == null ||
          _patterns[event.effect]!.priority >
              _patterns[best!.effect]!.priority) {
        best = event;
      }
    });
    confirmedGear = events.hasGear;
    if (best case final event?) play(event.effect, event.strength);
  }

  void play(HapticEffect effect, [double strength = 1]) {
    if (!active || !available || intensity <= 0 || disabled.contains(effect)) {
      return;
    }
    // Motor-only devices fall back to timed on/off for discrete effects.
    if (!amplitude &&
        (effect == HapticEffect.roughRoad || effect == HapticEffect.rpm)) {
      return;
    }
    final pattern = _patterns[effect]!;
    final now = _clock.elapsedMilliseconds;
    final last = _last[effect];
    if ((last != null && now - last < pattern.cooldown) ||
        (now < _until && pattern.priority < _priority)) {
      return;
    }
    _last[effect] = now;
    _priority = pattern.priority;
    _until = now + pattern.times.fold(0, (sum, length) => sum + length);
    unawaited(
      _invoke('play', {
        'times': pattern.times,
        'levels': [
          for (final level in pattern.levels)
            level == 0
                ? 0
                : (level * intensity * strength).round().clamp(1, 255),
        ],
      }),
    );
  }

  void setActive(bool value) {
    active = value;
    if (!active) {
      _until = 0;
      if (available) unawaited(_invoke('cancel'));
    }
  }

  Future<void> _invoke(String method, [Object? arguments]) async {
    try {
      await _channel.invokeMethod<void>(method, arguments);
    } on PlatformException {
      return;
    } on MissingPluginException {
      return;
    }
  }
}

class HapticSettingsDialog extends StatefulWidget {
  const HapticSettingsDialog({required this.service, super.key});
  final HapticService service;
  @override
  State<HapticSettingsDialog> createState() => _HapticSettingsDialogState();
}

class _HapticSettingsDialogState extends State<HapticSettingsDialog> {
  static const labels = {
    HapticEffect.button: 'Button press',
    HapticEffect.gear: 'Gear shift',
    HapticEffect.engineStart: 'Engine start',
    HapticEffect.engineStop: 'Engine stop',
    HapticEffect.collision: 'Impact inferred from damage',
    HapticEffect.hardBrake: 'Hard braking',
    HapticEffect.roughRoad: 'Surface jolt',
    HapticEffect.rpm: 'High RPM',
    HapticEffect.connectionLost: 'Connection loss',
  };
  @override
  Widget build(BuildContext context) {
    final service = widget.service;
    return AlertDialog(
      title: const Text('Haptic feedback'),
      scrollable: true,
      content: SizedBox(
        width: 400,
        child: Column(
          mainAxisSize: MainAxisSize.min,
          children: [
            Text(
              !service.available
                  ? 'No supported vibration motor detected.'
                  : service.amplitude
                  ? 'Intensity · ${(100 * service.intensity).round()}%'
                  : 'Fixed motor strength. Set intensity to zero to mute.',
            ),
            Slider(
              value: service.intensity,
              divisions: 20,
              onChanged: (value) => setState(() => service.intensity = value),
            ),
            for (final entry in labels.entries)
              SwitchListTile(
                contentPadding: EdgeInsets.zero,
                title: Text(entry.value),
                value: !service.disabled.contains(entry.key),
                onChanged: (enabled) => setState(() {
                  if (enabled) {
                    service.disabled.remove(entry.key);
                  } else {
                    service.disabled.add(entry.key);
                  }
                }),
              ),
          ],
        ),
      ),
      actions: [
        TextButton(
          onPressed: () => Navigator.pop(context),
          child: const Text('Done'),
        ),
      ],
    );
  }
}

class HapticScope extends InheritedWidget {
  const HapticScope({required this.service, required super.child, super.key});
  final HapticService service;
  static HapticService? of(BuildContext context) =>
      context.getInheritedWidgetOfExactType<HapticScope>()?.service;
  static void button(BuildContext context) =>
      of(context)?.play(HapticEffect.button);
  @override
  bool updateShouldNotify(HapticScope oldWidget) =>
      service != oldWidget.service;
}
