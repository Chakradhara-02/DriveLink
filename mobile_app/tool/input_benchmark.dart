import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math' as math;

import 'package:drivelink/controller/controller_input.dart';
import 'package:drivelink/network/protocol.dart';
import 'package:drivelink/network/receiver_link.dart';

Future<void> main(List<String> args) async {
  final port = int.parse(args[0]);
  final rate = int.parse(args[1]);
  final duration = Duration(milliseconds: int.parse(args[2]));
  if (duration.inSeconds < 3 || duration.inMilliseconds > 120000) {
    throw ArgumentError('Use a benchmark duration from 3 to 120 seconds');
  }
  final ticket = PairingTicket.parse(stdin.readLineSync()!);
  final input = ControllerInput();
  final now = Stopwatch()..start();
  final gaps = <double>[];
  final latency = <double>[];
  var first = 0, last = 0, sent = 0;
  final link = ReceiverLink(
    () {
      final age = now.elapsedMicroseconds / 1000000;
      input.moveJoystick(math.sin(age) * .8, 0);
      input.setPedal(Pedal.accelerator, .5);
      input.setPedal(Pedal.brake, .25);
      input.setPedal(Pedal.clutch, .1);
      return input.frame();
    },
    onInputSent: (micros) {
      first = first == 0 ? micros : first;
      if (last != 0) gaps.add((micros - last) / 1000);
      last = micros;
      sent++;
    },
  );
  final ready = Completer<void>();
  if (args.length > 3 && args[3] == 'idle') link.setInputActive(false);
  final updates = link.updates.listen((value) {
    if (value.latency case final sample?) latency.add(sample);
    if (value.status == LinkStatus.connected && !ready.isCompleted) {
      ready.complete();
    }
  });
  try {
    link.start(InternetAddress.loopbackIPv4, port, ticket, rate: rate);
    await ready.future.timeout(const Duration(seconds: 5));
    await Future<void>.delayed(duration);
  } finally {
    await updates.cancel();
    link.dispose();
  }
  if (sent < 2) throw StateError('No sustained input transmission');
  stdout.writeln(
    jsonEncode({
      'attempted': sent,
      'transmission_hz': (sent - 1) * 1000000 / (last - first),
      'gap_ms': gaps,
      'rtt_ms': latency,
    }),
  );
}
