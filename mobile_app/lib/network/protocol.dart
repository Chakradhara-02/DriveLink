import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:crypto/crypto.dart';

import '../controller/controller_frame.dart';

export '../controller/controller_frame.dart' show ControllerFrame;

const protocolVersion = 2;
const discoveryPort = 48102;
const defaultRate = 60;
const stateButtons = [
  'horn',
  'left_indicator',
  'right_indicator',
  'headlights',
  'parking_brake',
  'cruise_control',
  'camera',
];

bool isPrivateAddress(InternetAddress address) {
  if (address.type != InternetAddressType.IPv4) return false;
  final bytes = address.rawAddress;
  return address.address == '127.0.0.1' ||
      bytes[0] == 10 ||
      (bytes[0] == 172 && bytes[1] >= 16 && bytes[1] <= 31) ||
      (bytes[0] == 192 && bytes[1] == 168);
}

class PairingTicket {
  const PairingTicket._(this.fingerprint, this.field, this.credential);

  factory PairingTicket.parse(String text) {
    final value = text.trim().toLowerCase();
    if (!RegExp(r'^[0-9a-f]{64}:[0-9]{8}$').hasMatch(value)) {
      throw const FormatException(
        'Paste the full ticket from the PC receiver.',
      );
    }
    return PairingTicket._(value.substring(0, 64), 'code', value.substring(65));
  }

  factory PairingTicket.resume(String pin, Object? token) => _parseCredential(
    pin,
    'resume',
    token,
    RegExp(r'^[A-Za-z0-9_-]{80,254}={0,2}$'),
  );

  static PairingTicket _parseCredential(
    String pin,
    String field,
    Object? token,
    RegExp pattern,
  ) {
    if (!validPin(pin) || token is! String || !pattern.hasMatch(token)) {
      throw const FormatException('Invalid DriveLink pairing credentials.');
    }
    return PairingTicket._(pin, field, token);
  }

  static bool validPin(Object? value) =>
      value is String && RegExp(r'^[0-9a-f]{64}$').hasMatch(value);

  final String fingerprint;
  final String field, credential;
  bool get trusted => field == 'resume';

  bool matches(X509Certificate certificate) =>
      sha256.convert(certificate.der).toString() == fingerprint;
}

typedef QrPairing = ({InternetAddress address, int port, PairingTicket ticket});

QrPairing parsePairingQr(String text) {
  final uri = text.length <= 512 ? Uri.tryParse(text) : null;
  if (uri == null ||
      uri.scheme != 'drivelink' ||
      uri.host != 'pair' ||
      uri.path != '/v1' ||
      uri.hasPort ||
      uri.hasFragment ||
      uri.userInfo.isNotEmpty) {
    throw const FormatException(
      'Scan a DriveLink pairing code shown by the PC receiver.',
    );
  }
  final query = uri.queryParametersAll;
  String? value(String key) =>
      query[key]?.length == 1 ? query[key]!.single : null;
  final address = InternetAddress.tryParse(value('host') ?? '');
  final port = int.tryParse(value('port') ?? '');
  if (query.length != 4 ||
      address == null ||
      !isPrivateAddress(address) ||
      address.isLoopback ||
      port == null ||
      port < 1 ||
      port > 65535) {
    throw const FormatException(
      'The QR code has an invalid PC address or port.',
    );
  }
  return (
    address: address,
    port: port,
    ticket: PairingTicket._parseCredential(
      value('pin') ?? '',
      'pairing_token',
      value('token'),
      RegExp(r'^[0-9a-f]{64}$'),
    ),
  );
}

Uint8List fromHex(Object? input, int length) {
  if (input is! String ||
      input.length != length * 2 ||
      !RegExp(r'^[0-9a-f]+$').hasMatch(input)) {
    throw const FormatException('Invalid binary field');
  }
  return Uint8List.fromList([
    for (var index = 0; index < input.length; index += 2)
      int.parse(input.substring(index, index + 2), radix: 16),
  ]);
}

Uint8List encodeInput({
  required Uint8List session,
  required Hmac authenticator,
  required int sequence,
  required int timestamp,
  required ControllerFrame state,
}) => InputPacketEncoder(
  session,
  authenticator,
).encode(sequence, timestamp, state);

class InputPacketEncoder {
  InputPacketEncoder(Uint8List session, this._authenticator) {
    _packet.setRange(0, 4, const [68, 76, 78, 75]);
    _data.setUint8(4, protocolVersion);
    _packet.setRange(6, 22, session);
  }

  final Hmac _authenticator;
  final _packet = Uint8List(90);
  late final _data = ByteData.sublistView(_packet);
  late final _authenticated = Uint8List.sublistView(_packet, 0, 58);

  /// Send synchronously or copy the borrowed view before encoding another frame.
  Uint8List encode(int sequence, int timestamp, ControllerFrame state) {
    _data.setUint64(22, sequence);
    _data.setUint64(30, timestamp);
    _data.setFloat32(38, boundedAxis(state.steering, minimum: -1));
    _data.setFloat32(42, boundedAxis(state.accelerator));
    _data.setFloat32(46, boundedAxis(state.brake));
    _data.setFloat32(50, boundedAxis(state.clutch));
    var mask = 0;
    if (state.buttons.isNotEmpty) {
      for (var index = 0; index < stateButtons.length; index++) {
        if (state.buttons.contains(stateButtons[index])) mask |= 1 << index;
      }
    }
    _data.setUint32(54, mask);
    _packet.setRange(58, 90, _authenticator.convert(_authenticated).bytes);
    return _packet;
  }
}

Map<String, dynamic> decodeMessage(List<int> bytes) {
  if (bytes.length > 1024) throw const FormatException('Message is too large');
  final result = jsonDecode(utf8.decode(bytes));
  if (result is! Map<String, dynamic>) {
    throw const FormatException('Invalid message');
  }
  return result;
}
