import 'package:material_ui/material_ui.dart';

import '../controller/controller_input.dart';
import '../network/receiver_link.dart';
import 'design_system.dart';

class HomeScreen extends StatelessWidget {
  const HomeScreen({
    required this.connection,
    required this.openConnection,
    required this.openDrive,
    required this.openCalibration,
    required this.openTelemetry,
    required this.openAutomatic,
    required this.openLayouts,
    this.activeLayout,
    this.preferredMode = DriveMode.wheel,
    super.key,
  });

  final LinkUpdate connection;
  final VoidCallback openConnection;
  final ValueChanged<DriveMode> openDrive;
  final VoidCallback openCalibration;
  final VoidCallback openTelemetry;
  final VoidCallback openAutomatic;
  final VoidCallback? openLayouts;
  final String? activeLayout;
  final DriveMode preferredMode;

  @override
  Widget build(BuildContext context) {
    return PageFrame(
      children: [
        _HomeHeader(connection: connection, onConnect: openConnection),
        const SizedBox(height: 18),
        _TruckHero(onLaunch: openAutomatic),
        const SizedBox(height: 12),
        Wrap(
          spacing: 8,
          runSpacing: 8,
          children: [
            OutlinedButton.icon(
              onPressed: () => openDrive(preferredMode),
              icon: const Icon(Icons.sports_esports_outlined),
              label: const Text('Open cockpit'),
            ),
            OutlinedButton.icon(
              onPressed: openTelemetry,
              icon: const Icon(Icons.speed),
              label: const Text('Live telemetry'),
            ),
          ],
        ),
        const SizedBox(height: 24),
        const SectionTitle('Controller modes'),
        const SizedBox(height: 12),
        LayoutBuilder(
          builder: (context, box) {
            final columns = box.maxWidth >= 600 ? 3 : 1;
            final width = (box.maxWidth - (columns - 1) * 12) / columns;
            return Wrap(
              spacing: 12,
              runSpacing: 10,
              children: [
                for (final mode in DriveMode.values)
                  SizedBox(
                    width: width,
                    child: _ModeCard(mode: mode, onTap: () => openDrive(mode)),
                  ),
              ],
            );
          },
        ),
        const SizedBox(height: 12),
        OutlinedButton.icon(
          onPressed: openCalibration,
          icon: const Icon(Icons.tune),
          label: const Text('Steering calibration'),
        ),
        const SizedBox(height: 10),
        OutlinedButton.icon(
          onPressed: openLayouts,
          icon: const Icon(Icons.dashboard_customize_outlined),
          label: Text(
            activeLayout == null
                ? 'Controller layouts'
                : 'Controller layouts · $activeLayout',
          ),
        ),
      ],
    );
  }
}

class _HomeHeader extends StatelessWidget {
  const _HomeHeader({required this.connection, required this.onConnect});

  final LinkUpdate connection;
  final VoidCallback onConnect;

  @override
  Widget build(BuildContext context) {
    final connected = connection.status == LinkStatus.connected;
    final label = switch (connection.status) {
      LinkStatus.connected => 'PC connected',
      LinkStatus.connecting => 'Pairing',
      LinkStatus.retrying => 'Reconnecting',
      LinkStatus.rejected => 'Pairing rejected',
      LinkStatus.offline => 'PC offline',
    };
    return Wrap(
      alignment: WrapAlignment.spaceBetween,
      crossAxisAlignment: WrapCrossAlignment.center,
      spacing: 12,
      runSpacing: 10,
      children: [
        const SectionTitle('Drive'),
        Semantics(
          button: true,
          child: Tooltip(
            message: 'Open PC connection',
            child: InkWell(
              borderRadius: BorderRadius.circular(30),
              onTap: onConnect,
              child: Padding(
                padding: const EdgeInsets.symmetric(vertical: 10),
                child: StatusPill(
                  label,
                  color: connected ? DriveColors.green : DriveColors.muted,
                ),
              ),
            ),
          ),
        ),
      ],
    );
  }
}

class _TruckHero extends StatelessWidget {
  const _TruckHero({required this.onLaunch});

  final VoidCallback onLaunch;

  @override
  Widget build(BuildContext context) {
    return LayoutBuilder(
      builder: (context, box) {
        final compact = box.maxWidth < 520;
        return DecoratedBox(
          decoration: BoxDecoration(
            borderRadius: BorderRadius.circular(14),
            border: Border.all(color: DriveColors.line),
          ),
          child: ClipRRect(
            borderRadius: BorderRadius.circular(13),
            child: Stack(
              children: [
                Positioned.fill(
                  child: Image.asset(
                    'assets/truck-hero.webp',
                    fit: BoxFit.cover,
                    alignment: Alignment.centerRight,
                    excludeFromSemantics: true,
                  ),
                ),
                const Positioned.fill(
                  child: DecoratedBox(
                    decoration: BoxDecoration(
                      gradient: LinearGradient(
                        colors: [
                          Color(0xFC121417),
                          Color(0xC4121417),
                          Color(0x10121417),
                        ],
                        stops: [0, .48, 1],
                      ),
                    ),
                  ),
                ),
                ConstrainedBox(
                  constraints: BoxConstraints(minHeight: compact ? 210 : 274),
                  child: Padding(
                    padding: EdgeInsets.all(compact ? 20 : 28),
                    child: Column(
                      mainAxisAlignment: MainAxisAlignment.center,
                      crossAxisAlignment: CrossAxisAlignment.start,
                      children: [
                        Text(
                          'Euro Truck\nSimulator 2',
                          style: TextStyle(
                            color: Colors.white,
                            fontSize: compact ? 34 : 43,
                            fontWeight: FontWeight.w900,
                            letterSpacing: -1.7,
                            height: 1.0,
                          ),
                        ),
                        const SizedBox(height: 22),
                        FilledButton.icon(
                          onPressed: onLaunch,
                          icon: const Icon(Icons.play_arrow_rounded, size: 20),
                          label: const Text('ETS2 automatic cockpit'),
                        ),
                      ],
                    ),
                  ),
                ),
              ],
            ),
          ),
        );
      },
    );
  }
}

class _ModeCard extends StatelessWidget {
  const _ModeCard({required this.mode, required this.onTap});

  final DriveMode mode;
  final VoidCallback onTap;

  @override
  Widget build(BuildContext context) {
    final (icon, description) = switch (mode) {
      DriveMode.wheel => (Icons.adjust, 'Touch steering'),
      DriveMode.joystick => (
        Icons.gamepad_outlined,
        'Steer, accelerate and brake',
      ),
      DriveMode.motion => (
        Icons.screen_rotation_outlined,
        'Tilt the phone to steer',
      ),
    };
    return Material(
      color: DriveColors.panel,
      shape: RoundedRectangleBorder(
        borderRadius: BorderRadius.circular(15),
        side: const BorderSide(color: DriveColors.line),
      ),
      child: InkWell(
        onTap: onTap,
        borderRadius: BorderRadius.circular(15),
        child: Padding(
          padding: const EdgeInsets.symmetric(horizontal: 14, vertical: 14),
          child: Row(
            children: [
              Container(
                padding: const EdgeInsets.all(9),
                decoration: BoxDecoration(
                  color: DriveColors.blue.withValues(alpha: .12),
                  borderRadius: BorderRadius.circular(10),
                ),
                child: Icon(icon, color: DriveColors.blue, size: 21),
              ),
              const SizedBox(width: 11),
              Expanded(
                child: Column(
                  crossAxisAlignment: CrossAxisAlignment.start,
                  children: [
                    Text(
                      mode.label,
                      style: const TextStyle(fontWeight: FontWeight.w800),
                    ),
                    Text(
                      description,
                      style: const TextStyle(
                        color: DriveColors.muted,
                        fontSize: 11,
                      ),
                    ),
                  ],
                ),
              ),
              const Icon(
                Icons.arrow_outward_rounded,
                color: DriveColors.muted,
                size: 15,
              ),
            ],
          ),
        ),
      ),
    );
  }
}
