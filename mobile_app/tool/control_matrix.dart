import 'dart:async';
import 'dart:io';

import 'package:drivelink/controller/automatic_mapping.dart';
import 'package:drivelink/controller/controller_input.dart';
import 'package:drivelink/network/protocol.dart';
import 'package:drivelink/network/receiver_link.dart';

Future<void> main(List<String> arguments) async {
  final pairing = parsePairingQr(stdin.readLineSync()!);
  // The QR payload is validated as a private LAN address. Use the test receiver's
  // loopback socket so this test never opens a LAN listener.
  final address = InternetAddress.loopbackIPv4;
  final input = ControllerInput();
  final link = ReceiverLink(input.frame, onInputReset: input.reset);
  Future<void> delay(int ms) =>
      Future<void>.delayed(Duration(milliseconds: ms));
  void command(String action, String target) {
    if (!link.automatic(action, target)) {
      throw StateError('Could not send $action $target');
    }
  }

  try {
    final connected = link.updates.firstWhere(
      (state) => state.status == LinkStatus.connected,
    );
    link.start(
      address,
      int.parse(arguments.single),
      pairing.ticket,
      remember: true,
    );
    await connected.timeout(const Duration(seconds: 5));
    input.moveJoystick(.53, 0);
    input.setPedal(Pedal.accelerator, .75);
    for (final button in DriveButton.values) {
      if (button.momentary) {
        input.hold(button, true);
      } else {
        input.toggle(button);
      }
      link.publishInput();
      await delay(35);
      if (button.momentary) {
        input.hold(button, false);
      } else {
        input.toggle(button);
      }
      link.publishInput();
      await delay(20);
    }
    link.gear(true);
    link.gear(false);
    await delay(350);
    final ready = link.updates.firstWhere((_) => link.automaticReady);
    link.configureLayout(automaticPanMapping);
    await ready.timeout(const Duration(seconds: 5));
    input.moveJoystick(-.53, 0);
    input.setPedal(Pedal.accelerator, .75);
    input.setPedal(Pedal.brake, .25);
    link.publishInput();
    await delay(40);
    for (final range in ['range_drive', 'range_neutral', 'range_reverse']) {
      command('select', range);
      await delay(70);
    }
    command('press', 'horn');
    command('release', 'horn');
    for (final button in automaticMappingButtons.keys) {
      if (!button.startsWith('range_') && button != 'horn') {
        command('pulse', button);
      }
    }
    command('pan', 'camera_left');
    await delay(45);
    command('pan', 'camera_right');
    await delay(45);
    command('pan', 'center');
    await delay(180);
    link.resetAutomatic();
    await delay(40);
  } finally {
    link.dispose();
  }
}
