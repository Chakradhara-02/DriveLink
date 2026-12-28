import 'dart:io';

import 'protocol.dart';

class TrustedPc {
  const TrustedPc(this.name, this.address, this.port, this.ticket);

  final String name;
  final InternetAddress address;
  final int port;
  final PairingTicket ticket;

  factory TrustedPc.decode(Object? json) {
    if (json is Map<String, dynamic>) {
      final host = json['host'];
      final address = host is String ? InternetAddress.tryParse(host) : null;
      final port = json['port'];
      final name = json['name'];
      final pin = json['pin'];
      if (address != null &&
          isPrivateAddress(address) &&
          port is int &&
          port > 0 &&
          port <= 65535 &&
          name is String &&
          name.isNotEmpty &&
          name.length <= 48 &&
          pin is String) {
        return TrustedPc(
          name,
          address,
          port,
          PairingTicket.resume(pin, json['resume']),
        );
      }
    }
    throw const FormatException('Invalid trusted PC entry.');
  }

  Map<String, Object> encode() => {
    'name': name,
    'host': address.address,
    'port': port,
    'pin': ticket.fingerprint,
    'resume': ticket.credential,
  };
}
