import 'dart:async';

import 'package:material_ui/material_ui.dart';

import 'controller/automatic_input.dart';
import 'controller/automatic_mapping.dart';
import 'controller/cockpit_steering.dart';
import 'controller/controller_input.dart';
import 'controller/layout_profile.dart';
import 'controller/layout_store.dart';
import 'controller/motion_steering.dart';
import 'controller/steering_response.dart';
import 'controller/telemetry_events.dart';
import 'network/protocol.dart';
import 'network/discovery.dart';
import 'network/receiver_link.dart';
import 'network/telemetry_link.dart';
import 'network/trusted_pc.dart';
import 'network/trusted_pc_store.dart';
import 'presentation/automatic_cockpit.dart';
import 'presentation/automatic_tuning.dart';
import 'presentation/cockpit_window.dart';
import 'presentation/connection_screen.dart';
import 'presentation/design_system.dart';
import 'presentation/drive_screen.dart';
import 'presentation/driving_tuning_screen.dart';
import 'presentation/home_screen.dart';
import 'presentation/haptic_service.dart';
import 'presentation/layout_editor.dart';
import 'presentation/steering_calibration_screen.dart';
import 'presentation/telemetry_screen.dart';
import 'sensors/steering_sensors.dart';

class DriveLinkApp extends StatefulWidget {
  const DriveLinkApp({
    this.steeringSensors,
    this.controllerInput,
    this.hapticService,
    this.layoutStore = LayoutStore.platform,
    this.trustedStore = TrustedPcStore.platform,
    this.discover = discoverReceivers,
    super.key,
  });

  final SteeringSensors? steeringSensors;
  final ControllerInput? controllerInput;
  final HapticService? hapticService;
  final LayoutStore layoutStore;
  final TrustedPcStore trustedStore;
  final Future<List<ReceiverEndpoint>> Function() discover;

  @override
  State<DriveLinkApp> createState() => _DriveLinkAppState();
}

class _DriveLinkAppState extends State<DriveLinkApp> {
  late final ControllerInput input;
  late final AutomaticInput automaticInput;
  final _cockpitTuning = ValueNotifier<CockpitTuning>(defaultCockpitTuning);
  final _cockpitDamping = CockpitDamping();
  final _inputClock = Stopwatch()..start();
  final inputResets = ValueNotifier(0);
  final status = ValueNotifier<LinkUpdate>((
    status: LinkStatus.offline,
    latency: null,
    message: null,
  ));
  late final ReceiverLink link;
  late final _haptics = widget.hapticService ?? HapticService();
  final _events = TelemetryEvents();
  final _trusted = ValueNotifier<List<TrustedPc>>(const []);
  final _trustError = ValueNotifier<String?>(null);
  late Future<void> _trustWrites;
  late final StreamSubscription<LinkUpdate> _updates;
  late final StreamSubscription<TelemetryFrame> _telemetryUpdates;
  final telemetryFrame = ValueNotifier(
    const TelemetryFrame(TelemetryStatus.disconnected),
  );
  late final AppLifecycleListener _lifecycle;
  late final MotionSteering motion;
  DriveMode? _driveMode;
  LayoutProfile? _driveLayout;
  bool _previewing = false;
  bool _foreground = true;
  bool _dashboardOpen = false;
  bool _automaticOpen = false;
  LayoutLibrary _layouts = LayoutLibrary();
  bool _layoutsReady = false;
  String? _layoutLoadError;

  @override
  void initState() {
    super.initState();
    input = widget.controllerInput ?? ControllerInput();
    motion = MotionSteering(widget.steeringSensors ?? AndroidSteeringSensors());
    _trustWrites = _loadTrusted();
    link = ReceiverLink(
      _frame,
      onInputReset: _resetInput,
      onTrusted: _rememberPc,
    );
    automaticInput = AutomaticInput(link.automatic);
    link.setInputActive(false);
    unawaited(_loadLayouts());
    unawaited(
      _haptics.initialize().then((_) {
        if (mounted) _watchTelemetry();
      }),
    );
    _updates = link.updates.listen((value) {
      final previous = status.value.status;
      status.value = value;
      if (previous == LinkStatus.connected &&
          value.status == LinkStatus.retrying) {
        _haptics.play(HapticEffect.connectionLost);
      }
    });
    _telemetryUpdates = link.telemetry.frames.listen((value) {
      if (!value.sameDisplayAs(telemetryFrame.value)) {
        telemetryFrame.value = value;
      }
      _haptics.observe(_events, value, enabled: _driving);
    });
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        final foreground = state == AppLifecycleState.resumed;
        if (_foreground == foreground) return;
        _foreground = foreground;
        _haptics.setActive(foreground);
        _updateInputActivity();
        _watchTelemetry();
        if (_automaticOpen) unawaited(CockpitWindow.show(foreground));
        motion.setForeground(foreground);
        if (!foreground) _resetInput();
      },
    );
  }

  Future<void> _loadTrusted() async {
    try {
      final saved = await widget.trustedStore.load();
      if (mounted) _trusted.value = saved;
    } on Exception {
      if (mounted) {
        _trustError.value =
            'Saved PCs could not be loaded. Pair again using the QR or ticket.';
      }
    }
  }

  void _rememberPc(TrustedPc pc) => _changeTrusted((saved) {
    final matching = saved
        .where((entry) => entry.ticket.fingerprint == pc.ticket.fingerprint)
        .firstOrNull;
    if (matching != null &&
        matching.address == pc.address &&
        matching.port == pc.port &&
        matching.ticket.credential == pc.ticket.credential) {
      return saved;
    }
    return [
      pc,
      ...saved.where(
        (entry) => entry.ticket.fingerprint != pc.ticket.fingerprint,
      ),
    ].take(10).toList();
  });

  void _forgetPc(TrustedPc pc) => _changeTrusted(
    (saved) => saved
        .where((entry) => entry.ticket.fingerprint != pc.ticket.fingerprint)
        .toList(),
  );

  void _changeTrusted(List<TrustedPc> Function(List<TrustedPc>) change) {
    _trustWrites = _trustWrites.then((_) async {
      if (!mounted) return;
      final next = change(_trusted.value);
      if (identical(next, _trusted.value)) return;
      try {
        await widget.trustedStore.save(next);
        if (!mounted) return;
        _trusted.value = next;
        _trustError.value = null;
      } on Exception {
        if (mounted) {
          _trustError.value =
              'Could not save the trusted PC list to this phone.';
        }
      }
    });
  }

  void _resetInput() {
    input.reset();
    _cockpitDamping.reset();
    automaticInput.reset();
    if (_automaticOpen) link.resetAutomatic();
    motion.centerOutput();
    inputResets.value++;
    link.publishInput();
  }

  bool _controlsEnabled() =>
      _driving && (_automaticOpen ? link.automaticReady : link.controlsReady);

  bool get _driving =>
      _foreground && !_previewing && (_driveMode != null || _automaticOpen);
  void _updateInputActivity() {
    link.setInputActive(_driving);
    if (!_driving) {
      _events.reset();
      _haptics.confirmedGear = false;
    }
    _watchTelemetry();
  }

  void _watchTelemetry() => link.telemetry.watch(
    _foreground &&
        (_dashboardOpen || _automaticOpen || (_driving && _haptics.available)),
  );

  bool get _motionRequested =>
      (_automaticOpen && _cockpitTuning.value.gyro) ||
      _driveMode == DriveMode.motion &&
          (_driveLayout?.controls.any(
                (control) => control.kind == LayoutControl.steering,
              ) ??
              true);

  Future<void> _loadLayouts() async {
    try {
      final library = await widget.layoutStore.load();
      if (mounted) {
        setState(() {
          _layouts = library;
          _layoutsReady = true;
        });
      }
    } on Exception {
      if (mounted) {
        setState(() {
          _layoutLoadError = 'Saved profiles could not be loaded. The factory layout is active.';
          _layoutsReady = true;
        });
      }
    }
  }

  Future<void> _openLayouts(BuildContext context) => _openSetup(
    context,
    LayoutEditor(
      library: _layouts,
      loadError: _layoutLoadError,
      persist: (library) async {
        await widget.layoutStore.save(library);
        if (mounted) {
          setState(() {
            _layouts = library;
            _layoutLoadError = null;
          });
        }
      },
    ),
    motionPreview: false,
  );

  ControllerFrame _frame() {
    if (!_controlsEnabled()) return const ControllerFrame();
    if (_motionRequested) return input.frame(steeringOverride: motion.output);
    if (!_automaticOpen) return input.frame();
    return input.frame(
      steeringOverride: _cockpitDamping.sample(
        input.steering,
        _inputClock.elapsedMicroseconds / 1e6,
        _cockpitTuning.value.damping,
      ),
    );
  }

  Future<void> _openSetup(
    BuildContext context,
    Widget screen, {
    required bool motionPreview,
  }) async {
    if (_previewing) return;
    _previewing = true;
    _updateInputActivity();
    _resetInput();
    motion.setRequested(motionPreview);
    try {
      await Navigator.of(context)
          .push<void>(MaterialPageRoute(builder: (_) => screen));
    } finally {
      if (mounted) {
        _previewing = false;
        _updateInputActivity();
        motion.setRequested(_motionRequested);
        _resetInput();
      }
    }
  }

  Future<void> _openCalibration(BuildContext context) => _openSetup(
    context,
    SteeringCalibrationScreen(motion: motion),
    motionPreview: true,
  );

  Future<void> _openTelemetry(BuildContext context) async {
    _dashboardOpen = true;
    _watchTelemetry();
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => TelemetryScreen(frame: telemetryFrame),
        ),
      );
    } finally {
      _dashboardOpen = false;
      if (mounted) _watchTelemetry();
    }
  }

  Future<void> _openDrive(BuildContext context, DriveMode mode) async {
    if (_driveMode != null || _previewing || _automaticOpen) return;
    final layout = _layouts.active;
    final previousSteering = (
      sensitivity: input.steeringSensitivity,
      deadZone: input.steeringDeadZone,
      curve: input.steeringCurve,
    );
    final previousAutoCenter = input.autoCenterSteering;
    final previousPedals = {
      for (final pedal in Pedal.values) pedal: input.responseFor(pedal),
    };
    final previousMotionSettings = motion.settings;
    if (layout != null) {
      _applyResponse(layout.steering, layout.autoCenter, layout.pedals);
      motion.updateSettings(
        previousMotionSettings.copyWith(
          sensitivity: layout.steering.sensitivity,
          deadZone: layout.steering.deadZone,
          curve: layout.steering.curve,
        ),
      );
    }
    link.configureLayout(layout?.mapping?.toJson());
    _driveLayout = layout;
    _driveMode = mode;
    _updateInputActivity();
    _resetInput();
    motion.setRequested(_motionRequested);
    try {
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (routeContext) => DriveScreen(
            input: input,
            mode: mode,
            layout: layout,
            resets: inputResets,
            enabled: _controlsEnabled,
            status: status,
            shift: (shift) {
              if (_controlsEnabled()) link.gear(shift == GearShift.up);
            },
            publishInput: link.publishInput,
            motion: motion,
            openCalibration: () => _openCalibration(routeContext),
            openTuning: () => _openSetup(
              routeContext,
              DrivingTuningScreen(input: input),
              motionPreview: false,
            ),
          ),
        ),
      );
    } finally {
      if (mounted) {
        _driveMode = null;
        _updateInputActivity();
        _driveLayout = null;
        link.configureLayout(null);
        if (layout != null) {
          _applyResponse(previousSteering, previousAutoCenter, previousPedals);
          motion.updateSettings(previousMotionSettings);
        }
        motion.setRequested(false);
        _resetInput();
      }
    }
  }

  Future<void> _openAutomatic(BuildContext context) async {
    if (_driveMode != null || _automaticOpen || _previewing) return;
    final previous = (
      input.autoCenterSteering,
      input.wheelLockRadians,
      input.steeringDeadZone,
      input.steeringSensitivity,
      input.steeringCurve,
    );
    _automaticOpen = true;
    _applyCockpitTuning();
    _updateInputActivity();
    _watchTelemetry();
    _resetInput();
    try {
      await CockpitWindow.orient(true);
      if (!context.mounted) return;
      await CockpitWindow.show(_foreground);
      if (!context.mounted) return;
      await Navigator.of(context).push<void>(
        MaterialPageRoute(
          builder: (_) => AutomaticCockpit(
            input: input,
            commands: automaticInput,
            resets: inputResets,
            enabled: _controlsEnabled,
            link: status,
            telemetry: telemetryFrame,
            publishInput: link.publishInput,
            tuning: _cockpitTuning,
            motion: motion,
            resetWheelOutput: _cockpitDamping.reset,
            onTune: _tuneAutomatic,
            onCalibrate: _openCalibration,
          ),
        ),
      );
    } finally {
      if (mounted) {
        _resetInput();
        _automaticOpen = false;
        _updateInputActivity();
        _watchTelemetry();
        motion.setRequested(false);
        input.autoCenterSteering = previous.$1;
        input.wheelLockRadians = previous.$2;
        input.steeringDeadZone = previous.$3;
        input.steeringSensitivity = previous.$4;
        input.steeringCurve = previous.$5;
        link.configureLayout(null);
      }
      await CockpitWindow.show(false);
      await CockpitWindow.orient(false);
    }
  }

  void _applyCockpitTuning() {
    final tuning = _cockpitTuning.value;
    input.autoCenterSteering = tuning.autoCenter;
    input.wheelLockRadians = wheelLockRadians(tuning.rotation);
    input.steeringDeadZone = tuning.deadZone;
    input.steeringSensitivity = tuning.sensitivity;
    input.steeringCurve = SteeringCurve.linear;
    motion.setRequested(_motionRequested);
    link.configureLayout(
      tuning.cameraPan ? automaticPanMapping : automaticMapping,
    );
  }

  Future<void> _tuneAutomatic(BuildContext context) async {
    if (_previewing) return;
    _previewing = true;
    _updateInputActivity();
    _resetInput();
    try {
      final next = await showDialog<CockpitTuning>(
        context: context,
        builder: (_) => AutomaticTuningDialog(tuning: _cockpitTuning.value),
      );
      if (mounted && next != null) {
        _cockpitTuning.value = next;
        _applyCockpitTuning();
      }
    } finally {
      if (mounted) {
        _previewing = false;
        _resetInput();
        _updateInputActivity();
      }
    }
  }

  void _applyResponse(
    InputResponse steering,
    bool autoCenter,
    Map<Pedal, InputResponse> pedals,
  ) {
    input.steeringSensitivity = steering.sensitivity;
    input.steeringDeadZone = steering.deadZone;
    input.steeringCurve = steering.curve;
    input.autoCenterSteering = autoCenter;
    for (final pedal in Pedal.values) {
      input.setPedalResponse(pedal, pedals[pedal] ?? pedalResponse);
    }
  }

  @override
  void dispose() {
    _haptics.setActive(false);
    _lifecycle.dispose();
    unawaited(_updates.cancel());
    unawaited(_telemetryUpdates.cancel());
    link.dispose();
    automaticInput.dispose();
    _cockpitTuning.dispose();
    motion.dispose();
    inputResets.dispose();
    status.dispose();
    _trusted.dispose();
    _trustError.dispose();
    telemetryFrame.dispose();
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => MaterialApp(
    title: 'DriveLink',
    debugShowCheckedModeBanner: false,
    theme: driveTheme(),
    builder: (_, child) => HapticScope(service: _haptics, child: child!),
    home: Builder(
      builder: (context) => Scaffold(
        appBar: AppBar(
          title: const BrandMark(),
          actions: [
            IconButton(
              tooltip: 'Haptic settings',
              icon: const Icon(Icons.vibration),
              onPressed: () => showDialog<void>(
                context: context,
                builder: (_) => HapticSettingsDialog(service: _haptics),
              ),
            ),
          ],
        ),
        body: SafeArea(
          child: ValueListenableBuilder(
            valueListenable: status,
            builder: (context, state, _) => HomeScreen(
              connection: state,
              openConnection: () => Navigator.of(context).push<void>(
                MaterialPageRoute(
                  builder: (_) => ConnectionScreen(
                    link: link,
                    status: status,
                    trusted: _trusted,
                    forget: _forgetPc,
                    trustError: _trustError,
                    discover: widget.discover,
                  ),
                ),
              ),
              openDrive: (mode) => _openDrive(context, mode),
              openCalibration: () => _openCalibration(context),
              openTelemetry: () => _openTelemetry(context),
              openAutomatic: () => _openAutomatic(context),
              openLayouts: _layoutsReady ? () => _openLayouts(context) : null,
              activeLayout: _layouts.activeName,
              preferredMode: _layouts.active?.mode ?? DriveMode.wheel,
            ),
          ),
        ),
      ),
    ),
  );
}
