import 'dart:async';

import 'package:material_ui/material_ui.dart';
import 'package:mobile_scanner/mobile_scanner.dart';

import '../network/protocol.dart';

class QrPairingScreen extends StatefulWidget {
  const QrPairingScreen({super.key});

  @override
  State<QrPairingScreen> createState() => _QrPairingScreenState();
}

class _QrPairingScreenState extends State<QrPairingScreen> {
  final _scanner = MobileScannerController(
    formats: const [BarcodeFormat.qrCode],
  );
  late final AppLifecycleListener _lifecycle;
  bool _scanned = false;
  String? _message;

  @override
  void initState() {
    super.initState();
    _lifecycle = AppLifecycleListener(
      onStateChange: (state) {
        if (_scanned || !_scanner.value.hasCameraPermission) return;
        if (state == AppLifecycleState.resumed) {
          unawaited(_scanner.start());
        } else if (state == AppLifecycleState.inactive) {
          unawaited(_scanner.stop());
        }
      },
    );
  }

  void _detect(BarcodeCapture capture) {
    if (_scanned || !mounted) return;
    for (final barcode in capture.barcodes) {
      final text = barcode.rawValue;
      if (text == null) continue;
      try {
        final pairing = parsePairingQr(text);
        _scanned = true;
        Navigator.pop(context, pairing);
        return;
      } on FormatException {
        const message =
            'Use the QR from Windows Receiver → Pairing. The download QR opens GitHub.';
        if (_message != message) setState(() => _message = message);
      }
    }
  }

  @override
  void dispose() {
    _lifecycle.dispose();
    unawaited(_scanner.dispose());
    super.dispose();
  }

  @override
  Widget build(BuildContext context) => Scaffold(
    appBar: AppBar(title: const Text('Scan pairing QR')),
    body: SafeArea(
      child: Column(
        children: [
          Expanded(
            child: MobileScanner(
              controller: _scanner,
              onDetect: _detect,
              errorBuilder: (_, error) => Center(
                child: Padding(
                  padding: const EdgeInsets.all(24),
                  child: Text(
                    error.errorCode == MobileScannerErrorCode.permissionDenied
                        ? 'Allow camera access in Android Settings, or go back and enter the PC ticket manually.'
                        : 'Camera unavailable. Go back and use the PC address and pairing ticket.',
                  ),
                ),
              ),
            ),
          ),
          Padding(
            padding: const EdgeInsets.all(16),
            child: Text(
              _message ?? 'Point your camera at the QR code shown on the Windows receiver.',
            ),
          ),
        ],
      ),
    ),
  );
}
