import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'protocol.dart';

enum TelemetryStatus {
  disconnected,
  connecting,
  unavailable,
  closed,
  paused,
  stale,
  live,
}

class TelemetryFrame {
  const TelemetryFrame(this.status, [this.values = const {}]);

  final TelemetryStatus status;
  final Map<String, Object?> values;

  static const _eventFields = {
    'sample_ms',
    'effective_brake',
    'vertical_accel_mps2',
    'body_wear',
  };

  bool sameDisplayAs(TelemetryFrame other) {
    if (status != other.status) return false;
    for (final entry in values.entries) {
      if (!_eventFields.contains(entry.key) &&
          entry.value != other.values[entry.key]) {
        return false;
      }
    }
    for (final entry in other.values.entries) {
      if (!_eventFields.contains(entry.key) &&
          entry.value != null &&
          !values.containsKey(entry.key)) {
        return false;
      }
    }
    return true;
  }

  factory TelemetryFrame.decode(Map<String, dynamic> message) {
    if (message['type'] != 'telemetry' ||
        message['version'] != 1 ||
        message['values'] is! Map<String, dynamic>) {
      throw const FormatException('Invalid telemetry frame');
    }
    final status = switch (message['status']) {
      'unavailable' => TelemetryStatus.unavailable,
      'closed' => TelemetryStatus.closed,
      'paused' => TelemetryStatus.paused,
      'stale' => TelemetryStatus.stale,
      'live' => TelemetryStatus.live,
      _ => throw const FormatException('Invalid telemetry status'),
    };
    return TelemetryFrame(
      status,
      status == TelemetryStatus.live
          ? Map.unmodifiable(message['values'] as Map<String, dynamic>)
          : const {},
    );
  }

  double? number(String field) {
    final value = values[field];
    return value is num && value.isFinite ? value.toDouble() : null;
  }

  bool? flag(String field) {
    final value = values[field];
    return value is bool ? value : null;
  }
}

typedef TelemetryEndpoint = ({
  InternetAddress address,
  int port,
  PairingTicket ticket,
  String token,
});

class TelemetryLink {
  final _frames = StreamController<TelemetryFrame>.broadcast();
  Stream<TelemetryFrame> get frames => _frames.stream;
  TelemetryEndpoint? _endpoint;
  SecureSocket? _socket;
  int _generation = 0;
  bool _watching = false;

  void setEndpoint(TelemetryEndpoint? endpoint) {
    _endpoint = endpoint;
    _restart();
  }

  void watch(bool watching) {
    if (_watching == watching) return;
    _watching = watching;
    _restart();
  }

  void dispose() {
    watch(false);
    unawaited(_frames.close());
  }

  void _restart() {
    final generation = ++_generation;
    _socket?.destroy();
    final endpoint = _endpoint;
    _frames.add(const TelemetryFrame(TelemetryStatus.disconnected));
    if (_watching && endpoint != null) {
      _frames.add(const TelemetryFrame(TelemetryStatus.connecting));
      unawaited(_receive(generation, endpoint));
    }
  }

  Future<void> _receive(int generation, TelemetryEndpoint endpoint) async {
    const timeout = Duration(seconds: 2);
    while (generation == _generation) {
      SecureSocket? socket;
      StreamIterator<Map<String, dynamic>>? messages;
      try {
        final connection = await SecureSocket.connect(
          endpoint.address,
          endpoint.port,
          context: SecurityContext(withTrustedRoots: false),
          onBadCertificate: endpoint.ticket.matches,
          timeout: timeout,
        );
        socket = connection;
        if (generation != _generation) return;
        final certificate = connection.peerCertificate;
        if (certificate == null || !endpoint.ticket.matches(certificate)) {
          return;
        }
        _socket = connection;
        unawaited(connection.done.then<void>((_) {}, onError: (Object _) {}));
        connection.add(
          utf8.encode(
            '${jsonEncode({'type': 'telemetry_subscribe', 'version': 1, 'token': endpoint.token})}\n',
          ),
        );
        messages = StreamIterator(jsonMessages(connection));
        while (generation == _generation &&
            await messages.moveNext().timeout(timeout)) {
          if (generation == _generation) {
            _frames.add(TelemetryFrame.decode(messages.current));
          }
        }
      } on Exception {
        // The dashboard has its own retry and never resets driving input.
      } finally {
        socket?.destroy();
        await messages?.cancel();
        if (identical(_socket, socket)) _socket = null;
        if (generation == _generation) {
          _frames.add(const TelemetryFrame(TelemetryStatus.disconnected));
        }
      }
      if (generation == _generation) await Future<void>.delayed(timeout);
    }
  }
}

Stream<Map<String, dynamic>> jsonMessages(SecureSocket socket) async* {
  final line = <int>[];
  await for (final chunk in socket) {
    for (final byte in chunk) {
      if (byte == 10) {
        yield decodeMessage(line);
        line.clear();
      } else {
        line.add(byte);
        if (line.length >= 1024) {
          throw const FormatException('Message is too large');
        }
      }
    }
  }
}
