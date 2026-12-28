import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:drivelink/controller/automatic_mapping.dart';
import 'package:drivelink/controller/controller_input.dart';
import 'package:drivelink/network/discovery.dart';
import 'package:drivelink/network/protocol.dart';
import 'package:drivelink/network/receiver_link.dart';
import 'package:drivelink/network/telemetry_link.dart';

Future<void> main(List<String> args) async {
  final port = int.parse(args[0]);
  final ticket = stdin.readLineSync()!;
  final address = InternetAddress.loopbackIPv4;
  final discovered = await discoverReceivers(
    destination: address,
    port: int.parse(args[1]),
    timeout: const Duration(milliseconds: 500),
  );
  if (!discovered.any((endpoint) => endpoint.port == port)) {
    throw StateError('Receiver discovery failed');
  }
  stdout.writeln('discovered');

  final input = ControllerInput();
  final link = ReceiverLink(input.frame, onInputReset: input.reset);
  try {
    final changed = ticket.startsWith('0') ? '1' : '0';
    final rejected = link.updates.firstWhere(
      (update) => update.status == LinkStatus.rejected,
    );
    link.start(
      address,
      port,
      PairingTicket.parse('$changed${ticket.substring(1)}'),
    );
    await rejected.timeout(const Duration(seconds: 5));
    stdout.writeln('rejected-unpinned');
    var connected = link.updates.firstWhere((update) => update.latency != null);
    link.start(address, port, PairingTicket.parse(ticket), remember: true);
    await connected.timeout(const Duration(seconds: 5));
    final telemetryReady = link.telemetry.frames.firstWhere(
      (frame) => frame.status == TelemetryStatus.live,
    );
    link.telemetry.watch(true);
    final telemetry = await telemetryReady.timeout(const Duration(seconds: 4));
    if (telemetry.number('speed_mps') != 20 || telemetry.number('gear') != 6) {
      throw StateError('Unexpected ETS2 telemetry fixture values');
    }
    final layout = jsonDecode(
      File('../protocol/fixtures/layout-v1.json').readAsStringSync(),
    ) as Map<String, dynamic>;
    final mapped = link.updates.firstWhere(
      (update) =>
          update.status == LinkStatus.connected &&
          update.message == null &&
          link.controlsReady,
    );
    link.configureLayout(
      (layout['mapping'] as Map<String, dynamic>).cast<String, Object>(),
    );
    await mapped.timeout(const Duration(seconds: 4));
    final retry = link.updates.firstWhere(
      (update) => update.status == LinkStatus.retrying,
    );
    link.setRate(45);
    input
      ..moveJoystick(-.53, 0)
      ..setPedal(Pedal.accelerator, .75)
      ..setPedal(Pedal.brake, .25)
      ..setPedal(Pedal.clutch, .5)
      ..toggle(DriveButton.headlights)
      ..hold(DriveButton.horn, true);
    link.publishInput();
    input.hold(DriveButton.horn, false);
    link.publishInput();
    link.gear(true);
    stdout.writeln('connected');
    await retry.timeout(const Duration(seconds: 12));
    connected = link.updates.firstWhere((update) => update.latency != null);
    await connected.timeout(const Duration(seconds: 6));
    stdout.writeln('reconnected');
    final automatic = link.updates.firstWhere((_) => link.automaticReady);
    link.configureLayout(automaticPanMapping);
    await automatic.timeout(const Duration(seconds: 4));
    if (!link.automatic('select', 'range_drive') ||
        !link.automatic('pulse', 'camera') ||
        !link.automatic('pan', 'camera_right')) {
      throw StateError('Could not send automatic cockpit commands');
    }
    stdout.writeln('automatic');
    await Future<void>.delayed(const Duration(milliseconds: 300));
    link.resetAutomatic();
  } finally {
    link.dispose();
  }
}
