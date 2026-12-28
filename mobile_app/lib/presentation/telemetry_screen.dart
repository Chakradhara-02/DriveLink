import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../network/telemetry_link.dart';
import 'design_system.dart';

class TelemetryScreen extends StatefulWidget {
  const TelemetryScreen({required this.frame, super.key});

  final ValueListenable<TelemetryFrame> frame;

  @override
  State<TelemetryScreen> createState() => _TelemetryScreenState();
}

class _TelemetryScreenState extends State<TelemetryScreen> {
  bool imperial = false;

  String format(double? value, String unit, [int decimals = 0]) =>
      value == null ? '—' : '${value.toStringAsFixed(decimals)} $unit';

  String speed(double? value) => format(
    value == null ? null : value.abs() * (imperial ? 2.23693629 : 3.6),
    imperial ? 'mph' : 'km/h',
  );

  String volume(double? value) => format(
    value == null ? null : value / (imperial ? 3.785411784 : 1),
    imperial ? 'US gal' : 'L',
    imperial ? 1 : 0,
  );

  String distance(double? value) => format(
    value == null ? null : value / (imperial ? 1609.344 : 1000),
    imperial ? 'mi' : 'km',
    1,
  );

  String temperature(double? value) => format(
    value == null
        ? null
        : imperial
        ? value * 1.8 + 32
        : value,
    imperial ? '°F' : '°C',
  );

  String eta(double? seconds) {
    if (seconds == null || seconds < 0) return '—';
    final minutes = (seconds / 60).ceil();
    return minutes < 60
        ? '$minutes min'
        : '${minutes ~/ 60} h ${minutes % 60} min';
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Live telemetry')),
    body: SafeArea(
      child: ValueListenableBuilder<TelemetryFrame>(
        valueListenable: widget.frame,
        builder: (context, frame, _) {
          final (label, color) = switch (frame.status) {
            TelemetryStatus.live => ('ETS2 live', DriveColors.green),
            TelemetryStatus.paused => ('ETS2 paused', DriveColors.amber),
            TelemetryStatus.closed => ('ETS2 closed', DriveColors.muted),
            TelemetryStatus.stale => (
              'Telemetry interrupted',
              DriveColors.amber,
            ),
            TelemetryStatus.unavailable => (
              'ETS2 telemetry unavailable',
              DriveColors.muted,
            ),
            TelemetryStatus.connecting => (
              'Connecting to telemetry',
              DriveColors.blue,
            ),
            TelemetryStatus.disconnected => (
              'Telemetry disconnected',
              DriveColors.muted,
            ),
          };
          final gear = (frame.number('displayed_gear') ?? frame.number('gear'))
              ?.toInt();
          final transmission = switch (frame.values['transmission_mode']) {
            'arcade' => 'Simple automatic',
            'automatic' => 'Real automatic',
            'manual' => 'Sequential',
            'hshifter' => 'H-shifter',
            _ => '—',
          };
          final fuel = frame.number('fuel_l');
          final capacity = frame.number('fuel_capacity_l');
          final ratio = fuel != null && capacity != null && capacity > 0
              ? (fuel / capacity).clamp(0.0, 1.0).toDouble()
              : null;
          return PageFrame(
            children: [
              Wrap(
                alignment: WrapAlignment.spaceBetween,
                crossAxisAlignment: WrapCrossAlignment.center,
                spacing: 12,
                runSpacing: 8,
                children: [
                  StatusPill(label, color: color),
                  ToggleButtons(
                    isSelected: [!imperial, imperial],
                    onPressed: (index) => setState(() => imperial = index == 1),
                    borderRadius: BorderRadius.circular(10),
                    constraints: const BoxConstraints(
                      minWidth: 82,
                      minHeight: 40,
                    ),
                    children: const [Text('Metric'), Text('Imperial')],
                  ),
                ],
              ),
              const SizedBox(height: 14),
              Panel(
                color: const Color(0xFF111C2B),
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    const Text(
                      'Vehicle speed',
                      style: TextStyle(color: DriveColors.ice),
                    ),
                    Text(
                      speed(frame.number('speed_mps')),
                      style: const TextStyle(
                        fontSize: 49,
                        fontWeight: FontWeight.w800,
                        color: DriveColors.bright,
                      ),
                    ),
                    const Divider(),
                    Wrap(
                      spacing: 28,
                      runSpacing: 10,
                      children: [
                        _Reading(
                          'Engine speed',
                          format(frame.number('rpm'), 'RPM'),
                        ),
                        _Reading(
                          'Gear · $transmission',
                          gear == null
                              ? '—'
                              : gear == 0
                              ? 'N'
                              : gear < 0
                              ? 'R${-gear}'
                              : '$gear',
                        ),
                        _Reading(
                          'Coolant',
                          temperature(frame.number('coolant_c')),
                        ),
                      ],
                    ),
                  ],
                ),
              ),
              const SizedBox(height: 14),
              _DashboardPanels(
                children: [
                  _InstrumentPanel(
                    'Fuel & condition',
                    Icons.local_gas_station_outlined,
                    [
                      _Reading('Tank', '${volume(fuel)} / ${volume(capacity)}'),
                      if (ratio != null)
                        LinearProgressIndicator(
                          value: ratio,
                          semanticsLabel: 'Fuel level',
                        ),
                      _Reading(
                        'Truck damage (component wear)',
                        format(_percent(frame.number('truck_wear')), '%'),
                      ),
                      _Reading(
                        'First trailer damage (component wear)',
                        format(_percent(frame.number('trailer_wear')), '%'),
                      ),
                    ],
                  ),
                  _InstrumentPanel('Vehicle status', Icons.tune, [
                    Wrap(
                      spacing: 7,
                      runSpacing: 7,
                      children: [
                        _StatePill('Engine', frame.flag('engine_on')),
                        _StatePill(
                          'Parking brake',
                          frame.flag('parking_brake'),
                        ),
                        _StatePill(
                          'Left indicator',
                          frame.flag('left_indicator'),
                        ),
                        _StatePill(
                          'Right indicator',
                          frame.flag('right_indicator'),
                        ),
                        _StatePill('Low beam', frame.flag('low_beam')),
                        _StatePill('High beam', frame.flag('high_beam')),
                        _StatePill('Cruise', frame.flag('cruise_on')),
                      ],
                    ),
                    _Reading(
                      'Cruise set speed',
                      speed(frame.number('cruise_mps')),
                    ),
                  ]),
                  _InstrumentPanel('Navigation', Icons.navigation_outlined, [
                    _Reading(
                      'Remaining distance',
                      distance(frame.number('distance_m')),
                    ),
                    _Reading('Time remaining', eta(frame.number('eta_s'))),
                    _Reading(
                      'Speed limit',
                      speed(frame.number('speed_limit_mps')),
                    ),
                  ]),
                ],
              ),
            ],
          );
        },
      ),
    ),
  );
}

double? _percent(double? fraction) => fraction == null ? null : fraction * 100;

class _Reading extends StatelessWidget {
  const _Reading(this.label, this.value);
  final String label, value;

  @override
  Widget build(BuildContext context) => Column(
    crossAxisAlignment: CrossAxisAlignment.start,
    children: [
      Text(label, style: const TextStyle(color: DriveColors.muted)),
      Text(
        value,
        style: const TextStyle(fontSize: 19, fontWeight: FontWeight.w700),
      ),
    ],
  );
}

class _StatePill extends StatelessWidget {
  const _StatePill(this.label, this.active);
  final String label;
  final bool? active;

  @override
  Widget build(BuildContext context) => StatusPill(
    '$label ${active == null
        ? '—'
        : active!
        ? 'on'
        : 'off'}',
    color: active == true ? DriveColors.blue : DriveColors.muted,
  );
}

class _InstrumentPanel extends StatelessWidget {
  const _InstrumentPanel(this.title, this.icon, this.children);
  final String title;
  final IconData icon;
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => Panel(
    child: Column(
      crossAxisAlignment: CrossAxisAlignment.start,
      children: [
        Row(
          children: [
            Icon(icon, color: DriveColors.blue, size: 19),
            const SizedBox(width: 8),
            Expanded(
              child: Text(
                title,
                style: const TextStyle(fontWeight: FontWeight.w800),
              ),
            ),
          ],
        ),
        const SizedBox(height: 14),
        for (final child in children)
          Padding(padding: const EdgeInsets.only(bottom: 10), child: child),
      ],
    ),
  );
}

class _DashboardPanels extends StatelessWidget {
  const _DashboardPanels({required this.children});
  final List<Widget> children;

  @override
  Widget build(BuildContext context) => LayoutBuilder(
    builder: (_, box) {
      final columns = box.maxWidth >= 840
          ? 3
          : box.maxWidth >= 560
          ? 2
          : 1;
      final width = (box.maxWidth - (columns - 1) * 14) / columns;
      return Wrap(
        spacing: 14,
        runSpacing: 14,
        children: [
          for (final child in children) SizedBox(width: width, child: child),
        ],
      );
    },
  );
}
