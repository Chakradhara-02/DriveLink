import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:crypto/crypto.dart';

import 'discovery.dart';
import 'input_cadence.dart';
import 'protocol.dart';
import 'telemetry_link.dart';
import 'trusted_pc.dart';

enum LinkStatus { offline, connecting, connected, retrying, rejected }

typedef LinkUpdate = ({LinkStatus status, double? latency, String? message});

class ReceiverLink {
  ReceiverLink(
    this.readInput, {
    this.onInputReset,
    this.onInputSent,
    this.onTrusted,
  });

  final ControllerFrame Function() readInput;
  final void Function()? onInputReset;
  final void Function(int micros)? onInputSent;
  final void Function(TrustedPc)? onTrusted;
  final _updates = StreamController<LinkUpdate>.broadcast();
  final _clock = Stopwatch()..start();
  final telemetry = TelemetryLink();
  Stream<LinkUpdate> get updates => _updates.stream;
  SecureSocket? _socket;
  void Function()? _transmitInput;
  void Function()? _transmitLayout;
  void Function()? _rescheduleInput;
  bool Function(String, String?)? _automatic;
  Map<String, Object>? _layout;
  String? _layoutMessage;
  bool _layoutReady = true;
  int _generation = 0;
  int _gearId = 0;
  int _rate = defaultRate;
  bool _connected = false;
  bool _inputActive = true;
  bool _disposed = false;

  bool get controlsReady => !_connected || _layoutReady;
  bool get automaticReady =>
      _connected &&
      _layoutReady &&
      _layout?['automatic'] == true &&
      _automatic != null;

  bool automatic(String action, String target) =>
      automaticReady &&
      _inputActive &&
      (_automatic?.call(action, target) ?? false);

  void resetAutomatic() {
    if (automaticReady) _automatic?.call('reset', null);
  }

  /// Retain the session with a low-rate neutral stream outside active driving.
  void setInputActive(bool active) {
    if (active == _inputActive) return;
    _inputActive = active;
    _rescheduleInput?.call();
    if (!active) publishInput();
  }

  void configureLayout(Map<String, Object>? mapping) {
    if (identical(_layout, mapping)) return;
    _layout = mapping;
    _transmitLayout?.call();
  }

  void start(
    InternetAddress address,
    int port,
    PairingTicket ticket, {
    int rate = defaultRate,
    bool remember = false,
    bool rediscover = true,
    String? name,
  }) {
    if (!isPrivateAddress(address) ||
        port < 1 ||
        port > 65535 ||
        rate < 10 ||
        rate > 120) {
      throw const FormatException(
        'Use a private IPv4 address, a valid port, and 10–120 Hz.',
      );
    }
    stop();
    _rate = rate;
    final target = _Target(
      address,
      port,
      ticket,
      name ?? 'PC ${address.address}',
      remember,
      rediscover,
    );
    unawaited(_supervise(++_generation, target));
  }

  void setRate(int value) {
    if (value < 10 || value > 120) {
      throw const FormatException('Use a rate from 10 to 120 Hz.');
    }
    _rate = value;
    if (_connected) _send(_socket!, {'type': 'configure', 'rate_hz': value});
  }

  void gear(bool up) {
    if (_connected && _layoutReady && _inputActive) {
      _send(_socket!, {
        'type': 'gear',
        'id': ++_gearId,
        'action': up ? 'gear_up' : 'gear_down',
      });
    }
  }

  /// Send button transitions and safety resets without waiting for the next tick.
  void publishInput() => _transmitInput?.call();

  void stop() {
    _generation++;
    _connected = false;
    _transmitInput = null;
    _transmitLayout = null;
    _rescheduleInput = null;
    _automatic = null;
    _socket?.destroy();
    _socket = null;
    telemetry.setEndpoint(null);
    onInputReset?.call();
    _emit(LinkStatus.offline);
  }

  void dispose() {
    _disposed = true;
    stop();
    telemetry.dispose();
    unawaited(_updates.close());
  }

  void _emit(LinkStatus status, {double? latency, String? message}) {
    if (!_disposed) {
      _updates.add((
        status: status,
        latency: latency,
        message:
            message ?? (status == LinkStatus.connected ? _layoutMessage : null),
      ));
    }
  }

  Future<void> _supervise(int generation, _Target target) async {
    var delay = 400;
    _emit(LinkStatus.connecting);
    while (_generation == generation) {
      final reconnectHelp = target.rediscover
          ? 'Check LAN mode, Wi-Fi and Windows Firewall.'
          : 'Check USB tethering and the cable. If the USB address changed, scan a fresh QR.';
      var reason = 'Connection interrupted. $reconnectHelp';
      try {
        await _session(generation, target);
      } on _PairingRejected catch (error) {
        if (_generation == generation) {
          _emit(LinkStatus.rejected, message: error.message);
        }
        return;
      } on _RetryConnection catch (error) {
        reason = error.message;
      } on SocketException {
        reason =
            'Cannot reach ${target.address.address}:${target.port}. $reconnectHelp';
      } on TimeoutException {
        reason =
            'Receiver timed out. Check the TCP port and Windows Firewall. $reconnectHelp';
      } on FormatException {
        reason = 'Invalid receiver response. Check the port and update both DriveLink apps.';
      } on Exception {
        // The next session always gets fresh input credentials and sequence.
      } finally {
        if (_generation == generation) {
          if (_connected) delay = 400;
          _connected = false;
          onInputReset?.call();
        }
      }
      if (_generation != generation) return;
      _emit(LinkStatus.retrying, message: reason);
      await Future<void>.delayed(Duration(milliseconds: delay));
      delay = (delay * 2).clamp(400, 4000);
      if (_generation == generation &&
          target.rediscover &&
          target.ticket.trusted &&
          delay >= 1600) {
        try {
          final endpoints = await discoverReceivers(
            timeout: const Duration(milliseconds: 500),
          );
          final match = endpoints
              .where((pc) => pc.pin == target.ticket.fingerprint)
              .firstOrNull;
          if (match != null && _generation == generation) {
            target.address = match.address;
            target.port = match.port;
          }
        } on SocketException {
          // Keep the last verified endpoint as the fallback.
        }
      }
    }
  }

  Future<void> _session(int generation, _Target target) async {
    final address = target.address;
    final port = target.port;
    final ticket = target.ticket;
    var wrongPin = false;
    final SecureSocket tcp;
    try {
      tcp = await SecureSocket.connect(
        address,
        port,
        context: SecurityContext(withTrustedRoots: false),
        timeout: const Duration(seconds: 3),
        onBadCertificate: (certificate) {
          wrongPin = !ticket.matches(certificate);
          return !wrongPin;
        },
      );
    } on HandshakeException {
      if (wrongPin) {
        throw const _PairingRejected(
          'Receiver identity changed. Confirm the PC and pair again using its QR or ticket.',
        );
      }
      rethrow;
    }
    StreamIterator<Map<String, dynamic>>? messages;
    RawDatagramSocket? udp;
    InputCadence? ticker;
    void Function()? transmitInput;
    void Function()? transmitLayout;
    void Function()? rescheduleInput;
    bool Function(String, String?)? sendAutomatic;
    try {
      if (_generation != generation) return;
      final certificate = tcp.peerCertificate;
      if (certificate == null || !ticket.matches(certificate)) {
        throw const _PairingRejected(
          'Receiver identity changed. Confirm the PC and pair again using its QR or ticket.',
        );
      }
      _socket = tcp;
      unawaited(
        tcp.done.then<void>(
          (_) {},
          onError: (Object error) {
            tcp.destroy();
          },
        ),
      );
      messages = StreamIterator(jsonMessages(tcp));
      final sent = _clock.elapsedMilliseconds;
      _send(tcp, {
        'type': 'hello',
        'version': protocolVersion,
        'name': 'DriveLink Android',
        ticket.field: ticket.credential,
        if (target.remember && !ticket.trusted) 'remember': true,
        'rate_hz': _rate,
      });
      if (!await messages.moveNext().timeout(const Duration(seconds: 3))) {
        return;
      }
      final reply = messages.current;
      if (reply['type'] == 'error') {
        switch (reply['reason']) {
          case 'invalid pairing code':
            throw const _PairingRejected(
              'Pairing ticket rejected. Copy the current ticket from the PC.',
            );
          case 'invalid or expired QR token':
            throw const _PairingRejected(
              'QR code expired or was already used. Generate a new code on the PC.',
            );
          case 'trusted connection expired':
            throw const _PairingRejected(
              'Saved trust expired or was cleared. Pair again on the PC.',
            );
          case 'receiver busy':
            throw const _RetryConnection(
              'Another phone is connected. Disconnect it to continue.',
            );
          case 'pairing temporarily throttled':
            throw const _RetryConnection(
              'The receiver is temporarily limiting pairing attempts. Retrying.',
            );
          default:
            throw const _PairingRejected(
              'Pairing was rejected. Check the receiver version and pair again.',
            );
        }
      }
      final udpPort = reply['udp_port'];
      final serverTime = reply['server_ms'];
      final initialRate = reply['rate_hz'];
      if (reply['type'] != 'welcome' ||
          reply['version'] != protocolVersion ||
          udpPort is! int ||
          udpPort < 1 ||
          udpPort > 65535 ||
          serverTime is! int ||
          serverTime < 0 ||
          initialRate is! int ||
          initialRate < 10 ||
          initialRate > 120) {
        throw const FormatException('Invalid receiver handshake');
      }
      var offset = serverTime - (sent + _clock.elapsedMilliseconds) ~/ 2;
      final encoder = InputPacketEncoder(
        fromHex(reply['session'], 16),
        Hmac(sha256, fromHex(reply['key'], 32)),
      );
      final socket = await RawDatagramSocket.bind(InternetAddress.anyIPv4, 0);
      udp = socket;
      socket.readEventsEnabled = false;
      socket.writeEventsEnabled = false;
      if (_generation != generation) return;
      if (target.remember && reply.containsKey('resume')) {
        target.ticket = PairingTicket.resume(
          ticket.fingerprint,
          reply['resume'],
        );
      } else if (ticket.field == 'pairing_token') {
        throw const _PairingRejected(
          'The receiver did not issue trusted credentials. Update it and scan a fresh code.',
        );
      }
      if (target.ticket.trusted) {
        onTrusted?.call(
          TrustedPc(
            target.name,
            address,
            port,
            target.ticket,
            usb: !target.rediscover,
          ),
        );
      }
      onInputReset?.call();
      _connected = true;
      _gearId = 0;
      _layoutReady = _layout == null;
      _layoutMessage = null;
      final telemetryToken = reply['telemetry_token'];
      if (reply['telemetry_version'] == 1 &&
          telemetryToken is String &&
          RegExp(r'^[0-9a-f]{64}$').hasMatch(telemetryToken)) {
        telemetry.setEndpoint((
          address: address,
          port: port,
          ticket: ticket,
          token: telemetryToken,
        ));
      }
      var sequence = 0;
      var layoutId = 0;
      var automaticId = 0;
      double? lastLatency;
      var probeSent = 0;
      var probeId = 0;
      var lastServerPing = _clock.elapsedMilliseconds;
      var lastTimestamp = 0;
      void sendSnapshot() {
        if (_generation != generation) return;
        final candidate = _clock.elapsedMilliseconds + offset;
        if (candidate > lastTimestamp) lastTimestamp = candidate;
        final sentBytes = socket.send(
          encoder.encode(
            sequence++,
            lastTimestamp,
            _layoutReady && _inputActive
                ? readInput()
                : const ControllerFrame(),
          ),
          address,
          udpPort,
        );
        if (sentBytes != 0) onInputSent?.call(_clock.elapsedMicroseconds);
      }

      void publishSnapshot() {
        try {
          sendSnapshot();
        } on SocketException {
          tcp.destroy();
        }
      }

      transmitInput = publishSnapshot;
      _transmitInput = transmitInput;
      transmitLayout = () {
        final wantsAutomatic = _layout?['automatic'] == true;
        final supported =
            reply['layout_version'] == 1 &&
            (!wantsAutomatic || reply['automatic_version'] == 1);
        _layoutReady = !supported && _layout == null;
        _layoutMessage = supported
            ? 'Applying vJoy assignments…'
            : _layout == null
            ? null
            : wantsAutomatic
            ? 'Update the receiver for the automatic cockpit.'
            : 'Update the receiver to use mobile vJoy assignments.';
        final cutoff = sequence - 1;
        onInputReset?.call();
        if (supported) {
          try {
            _send(tcp, {
              'type': 'layout',
              'version': 1,
              'id': ++layoutId,
              'after_sequence': cutoff,
              'mapping': _layout,
            });
          } on Exception {
            tcp.destroy();
          }
        }
        _emit(LinkStatus.connected, latency: lastLatency);
      };
      _transmitLayout = transmitLayout;
      if (reply['automatic_version'] == 1) {
        sendAutomatic = (action, target) {
          try {
            _send(tcp, {
              'type': 'automatic',
              'version': 1,
              'id': ++automaticId,
              'action': action,
              'target': target,
              if (action == 'reset') 'after_sequence': sequence - 1,
            });
            return true;
          } on Exception {
            tcp.destroy();
            return false;
          }
        };
        _automatic = sendAutomatic;
      }
      if (_layout != null) {
        transmitLayout();
      } else {
        _emit(LinkStatus.connected);
      }
      var negotiatedRate = initialRate;
      final cadence = InputCadence(() => _clock.elapsedMicroseconds, () {
        final now = _clock.elapsedMilliseconds;
        if (now - lastServerPing > 2500) {
          tcp.destroy();
          return;
        }
        try {
          sendSnapshot();
          if (now - probeSent >= 600 || probeId == 0) {
            probeSent = now;
            _send(tcp, {'type': 'probe', 'id': ++probeId});
          }
        } on Exception {
          tcp.destroy();
        }
      });
      ticker = cadence;
      rescheduleInput = () => cadence.start(_inputActive ? negotiatedRate : 10);
      _rescheduleInput = rescheduleInput;
      rescheduleInput();
      if (_rate != initialRate) {
        _send(tcp, {'type': 'configure', 'rate_hz': _rate});
      }
      while (await messages.moveNext().timeout(const Duration(seconds: 3))) {
        final message = messages.current;
        final id = message['id'];
        if (message['type'] == 'ping' && id is int) {
          lastServerPing = _clock.elapsedMilliseconds;
          _send(tcp, {'type': 'pong', 'id': id});
        } else if (message['type'] == 'probe_ack' && id == probeId) {
          final now = _clock.elapsedMilliseconds;
          final rtt = now - probeSent;
          final remoteTime = message['server_ms'];
          if (remoteTime is int && rtt <= 250) {
            offset = remoteTime - (probeSent + now) ~/ 2;
          }
          lastLatency = rtt.toDouble();
          _emit(LinkStatus.connected, latency: lastLatency);
        } else if (message['type'] == 'configured') {
          final rate = message['rate_hz'];
          if (rate is int && rate >= 10 && rate <= 120) {
            negotiatedRate = rate;
            rescheduleInput();
          }
        } else if (message['type'] == 'layout_ack' &&
            id == layoutId &&
            layoutId > 0) {
          _layoutReady = message['accepted'] == true;
          final reason = message['reason'];
          _layoutMessage = _layoutReady
              ? null
              : reason is String
              ? reason
              : 'The receiver rejected the vJoy assignments.';
          onInputReset?.call();
          _emit(LinkStatus.connected, latency: lastLatency);
        } else if (message['type'] == 'automatic_ack' &&
            _layout?['automatic'] == true &&
            automaticReady) {
          if (message['accepted'] != true) {
            _layoutMessage = 'The receiver rejected a cockpit command.';
            _emit(LinkStatus.connected, latency: lastLatency);
          } else if (_layoutMessage ==
              'The receiver rejected a cockpit command.') {
            _layoutMessage = null;
            _emit(LinkStatus.connected, latency: lastLatency);
          }
        }
      }
    } finally {
      if (_generation == generation) telemetry.setEndpoint(null);
      if (identical(_transmitInput, transmitInput)) _transmitInput = null;
      if (identical(_transmitLayout, transmitLayout)) _transmitLayout = null;
      if (identical(_rescheduleInput, rescheduleInput)) _rescheduleInput = null;
      if (identical(_automatic, sendAutomatic)) _automatic = null;
      ticker?.cancel();
      udp?.close();
      tcp.destroy();
      await messages?.cancel();
      if (identical(_socket, tcp)) _socket = null;
    }
  }

  static void _send(SecureSocket socket, Map<String, Object?> message) =>
      socket.add(utf8.encode('${jsonEncode(message)}\n'));
}

class _PairingRejected implements Exception {
  const _PairingRejected(this.message);
  final String message;
}

class _RetryConnection implements Exception {
  const _RetryConnection(this.message);
  final String message;
}

class _Target {
  _Target(
    this.address,
    this.port,
    this.ticket,
    this.name,
    this.remember,
    this.rediscover,
  );
  InternetAddress address;
  int port;
  PairingTicket ticket;
  final String name;
  final bool remember;
  final bool rediscover;
}
