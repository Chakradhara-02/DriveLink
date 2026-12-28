import 'dart:async';
import 'dart:io';

import 'package:flutter/foundation.dart';
import 'package:material_ui/material_ui.dart';

import '../network/discovery.dart';
import '../network/protocol.dart';
import '../network/receiver_link.dart';
import '../network/trusted_pc.dart';
import 'design_system.dart';
import 'qr_pairing_screen.dart';

class ConnectionScreen extends StatefulWidget {
  const ConnectionScreen({
    required this.link,
    required this.status,
    required this.trusted,
    required this.forget,
    required this.trustError,
    this.discover = discoverReceivers,
    super.key,
  });

  final ReceiverLink link;
  final ValueListenable<LinkUpdate> status;
  final ValueListenable<List<TrustedPc>> trusted;
  final ValueChanged<TrustedPc> forget;
  final ValueListenable<String?> trustError;
  final Future<List<ReceiverEndpoint>> Function() discover;

  @override
  State<ConnectionScreen> createState() => _ConnectionScreenState();
}

class _ConnectionScreenState extends State<ConnectionScreen> {
  final _host = TextEditingController();
  final _port = TextEditingController(text: '48100');
  final _rate = TextEditingController(text: '$defaultRate');
  final _ticket = TextEditingController();
  List<ReceiverEndpoint> _receivers = [];
  String? _error;
  String? _discoveryMessage;
  bool _searching = false;
  bool _usb = false;
  String? _receiverName;

  @override
  void initState() {
    super.initState();
    unawaited(_discover());
  }

  Future<void> _discover() async {
    setState(() {
      _searching = true;
      _discoveryMessage = null;
    });
    try {
      final results = await widget.discover();
      if (mounted) {
        setState(() {
          _receivers = results;
          if (results.isEmpty) {
            _discoveryMessage =
                'No PCs found. Check LAN mode or enter the address below.';
          }
        });
      }
    } on SocketException {
      if (mounted) {
        setState(
          () => _discoveryMessage =
              'Discovery unavailable. Try connecting by IPv4 address.',
        );
      }
    } finally {
      if (mounted) setState(() => _searching = false);
    }
  }

  void _connect() {
    final address = InternetAddress.tryParse(_host.text.trim());
    final port = int.tryParse(_port.text.trim());
    final rate = int.tryParse(_rate.text.trim());
    try {
      if (address == null || port == null || rate == null) {
        throw const FormatException(
          'Enter an IPv4 address, TCP port, and input rate.',
        );
      }
      widget.link.start(
        address,
        port,
        PairingTicket.parse(_ticket.text),
        rate: rate,
        remember: true,
        rediscover: !_usb,
        name: _receiverName,
      );
      setState(() => _error = null);
      FocusScope.of(context).unfocus();
    } on FormatException catch (error) {
      setState(() => _error = error.message);
    }
  }

  Future<void> _scan() async {
    final result = await Navigator.of(context).push<QrPairing>(
      MaterialPageRoute(builder: (_) => const QrPairingScreen()),
    );
    if (!mounted || result == null) return;
    _host.text = result.address.address;
    _port.text = '${result.port}';
    final match = _receivers
        .where(
          (pc) =>
              pc.pin == result.ticket.fingerprint &&
              pc.address == result.address,
        )
        .firstOrNull;
    _start(
      result.address,
      result.port,
      result.ticket,
      name: match?.name,
      remember: true,
    );
  }

  void _connectSaved(TrustedPc pc) {
    if (_usb) {
      final address = InternetAddress.tryParse(_host.text.trim());
      final port = int.tryParse(_port.text.trim());
      if (address == null || port == null) {
        setState(
          () => _error =
              'Enter the Windows USB adapter IPv4 address and TCP port.',
        );
        return;
      }
      _start(address, port, pc.ticket, name: pc.name);
      return;
    }
    final match = _receivers
        .where((endpoint) => endpoint.pin == pc.ticket.fingerprint)
        .firstOrNull;
    _start(
      match?.address ?? pc.address,
      match?.port ?? pc.port,
      pc.ticket,
      name: pc.name,
    );
  }

  void _start(
    InternetAddress address,
    int port,
    PairingTicket ticket, {
    String? name,
    bool remember = false,
  }) {
    try {
      final rate = int.tryParse(_rate.text.trim()) ?? 0;
      widget.link.start(
        address,
        port,
        ticket,
        rate: rate,
        remember: remember,
        rediscover: !_usb,
        name: name,
      );
      setState(() => _error = null);
    } on FormatException catch (error) {
      setState(() => _error = error.message);
    }
  }

  @override
  void dispose() {
    for (final field in [_host, _port, _rate, _ticket]) {
      field.dispose();
    }
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('PC connection')),
    body: SafeArea(
      child: PageFrame(
        children: [
          ToggleButtons(
            constraints: const BoxConstraints(minWidth: 106, minHeight: 42),
            isSelected: [!_usb, _usb],
            onPressed: (index) {
              if (_usb == (index == 1)) return;
              setState(() {
                _usb = index == 1;
                _host.clear();
                _receiverName = null;
                _error = null;
              });
              if (!_usb && !_searching) unawaited(_discover());
            },
            children: const [Text('Wi-Fi'), Text('USB tethering')],
          ),
          if (_usb)
            const Padding(
              padding: EdgeInsets.symmetric(vertical: 12),
              child: Text(
                'Connect a data cable and enable USB tethering in Android Settings. In DriveLink Receiver → Settings, refresh interfaces, choose the USB adapter and enable LAN. Start the server, then scan its QR or enter the USB adapter address.',
              ),
            ),
          if (Platform.isAndroid)
            FilledButton.icon(
              onPressed: _scan,
              icon: const Icon(Icons.qr_code_scanner),
              label: const Text('Scan pairing QR'),
            ),
          ValueListenableBuilder(
            valueListenable: widget.trusted,
            builder: (_, saved, _) => Column(
              children: [
                for (final pc in saved)
                  ListTile(
                    leading: const Icon(Icons.verified_user_outlined),
                    title: Text(pc.name),
                    subtitle: Text(
                      'Trusted · ${pc.address.address}:${pc.port}',
                    ),
                    onTap: () => _connectSaved(pc),
                    trailing: IconButton(
                      icon: const Icon(Icons.delete_outline),
                      tooltip: 'Forget ${pc.name}',
                      onPressed: () => widget.forget(pc),
                    ),
                  ),
              ],
            ),
          ),
          ValueListenableBuilder(
            valueListenable: widget.trustError,
            builder: (_, error, _) =>
                error == null ? const SizedBox.shrink() : Text(error),
          ),
          if (!_usb)
            OutlinedButton.icon(
              onPressed: _searching ? null : _discover,
              icon: const Icon(Icons.wifi_find),
              label: const Text('Discover receivers'),
            ),
          if (!_usb && _searching) const LinearProgressIndicator(),
          if (!_usb && _discoveryMessage != null) Text(_discoveryMessage!),
          for (final receiver in _usb ? const <ReceiverEndpoint>[] : _receivers)
            ListTile(
              leading: const Icon(Icons.computer),
              title: Text(receiver.name),
              subtitle: Text('${receiver.address.address}:${receiver.port}'),
              onTap: () {
                _host.text = receiver.address.address;
                _port.text = '${receiver.port}';
                _receiverName = receiver.name;
                setState(() => _error = null);
              },
            ),
          const SizedBox(height: 12),
          Panel(
            child: Column(
              crossAxisAlignment: CrossAxisAlignment.stretch,
              children: [
                TextField(
                  controller: _host,
                  onChanged: (_) => _receiverName = null,
                  keyboardType: const TextInputType.numberWithOptions(
                    decimal: true,
                  ),
                  decoration: const InputDecoration(
                    labelText: 'PC IPv4 address',
                  ),
                ),
                const SizedBox(height: 12),
                Row(
                  children: [
                    Expanded(
                      child: TextField(
                        controller: _port,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'TCP port',
                        ),
                      ),
                    ),
                    const SizedBox(width: 12),
                    Expanded(
                      child: TextField(
                        controller: _rate,
                        keyboardType: TextInputType.number,
                        decoration: const InputDecoration(
                          labelText: 'Input rate (Hz)',
                        ),
                      ),
                    ),
                  ],
                ),
                const SizedBox(height: 12),
                TextField(
                  controller: _ticket,
                  obscureText: true,
                  autocorrect: false,
                  enableSuggestions: false,
                  decoration: const InputDecoration(
                    labelText: 'Pairing ticket',
                    helperText: 'Copy the full ticket from the PC receiver.',
                  ),
                ),
                const SizedBox(height: 14),
                FilledButton(
                  onPressed: _connect,
                  child: const Text('Pair with PC'),
                ),
                if (_error != null)
                  Padding(
                    padding: const EdgeInsets.only(top: 8),
                    child: Text(
                      _error!,
                      style: const TextStyle(color: DriveColors.red),
                    ),
                  ),
              ],
            ),
          ),
          const SizedBox(height: 12),
          ValueListenableBuilder(
            valueListenable: widget.status,
            builder: (context, value, _) => Panel(
              child: Column(
                crossAxisAlignment: CrossAxisAlignment.start,
                children: [
                  Text(switch (value.status) {
                    LinkStatus.connected =>
                      value.latency == null
                          ? 'Connected'
                          : 'Connected · ${value.latency!.round()} ms RTT',
                    LinkStatus.connecting => 'Pairing',
                    LinkStatus.retrying => 'Reconnecting',
                    LinkStatus.rejected => 'Pairing rejected',
                    LinkStatus.offline => 'Disconnected',
                  }),
                  if (value.message != null) Text(value.message!),
                  if (value.status != LinkStatus.offline)
                    TextButton(
                      onPressed: widget.link.stop,
                      child: const Text('Disconnect'),
                    ),
                ],
              ),
            ),
          ),
        ],
      ),
    ),
  );
}
