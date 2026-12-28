import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'protocol.dart';

typedef ReceiverEndpoint = ({
  String name,
  InternetAddress address,
  int port,
  String? pin,
});

Future<List<ReceiverEndpoint>> discoverReceivers({
  InternetAddress? destination,
  int port = discoveryPort,
  Duration timeout = const Duration(seconds: 1),
}) async {
  final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
  socket.broadcastEnabled = true;
  socket.writeEventsEnabled = false;
  final results = <String, ReceiverEndpoint>{};
  final listener = socket.listen((event) {
    if (event != RawSocketEvent.read) return;
    while (true) {
      final packet = socket.receive();
      if (packet == null) return;
      if (!isPrivateAddress(packet.address)) continue;
      try {
        final message = decodeMessage(packet.data);
        final address = InternetAddress.tryParse(
          message['host'] as String? ?? '',
        );
        final name = message['name'];
        final port = message['tcp_port'];
        if (message['type'] != 'receiver' ||
            message['version'] != protocolVersion ||
            address == null ||
            address != packet.address ||
            name is! String ||
            name.isEmpty ||
            name.length > 48 ||
            port is! int ||
            port < 1 ||
            port > 65535) {
          continue;
        }
        final key = '${address.address}:$port';
        if (results.length >= 32 && !results.containsKey(key)) continue;
        results[key] = (
          name: name,
          address: address,
          port: port,
          pin: PairingTicket.validPin(message['pin'])
              ? message['pin'] as String
              : null,
        );
      } on FormatException {
        continue;
      } on TypeError {
        continue;
      }
    }
  });
  try {
    final query = ascii.encode('DLNK_DISCOVER_V2');
    final target = destination ?? InternetAddress('255.255.255.255');
    socket.send(query, target, port);
    await Future<void>.delayed(timeout ~/ 2);
    socket.send(query, target, port);
    await Future<void>.delayed(timeout ~/ 2);
    return results.values.toList(growable: false);
  } finally {
    socket.close();
    await listener.cancel();
  }
}
