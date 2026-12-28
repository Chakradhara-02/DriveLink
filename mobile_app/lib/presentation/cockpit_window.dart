import 'dart:io';

import 'package:flutter/services.dart';

abstract final class CockpitWindow {
  static const _channel = MethodChannel('drivelink/cockpit_window');

  static Future<void> orient(bool cockpit) async {
    if (!Platform.isAndroid) return;
    await SystemChrome.setPreferredOrientations(
      cockpit
          ? const [
              DeviceOrientation.landscapeLeft,
              DeviceOrientation.landscapeRight,
            ]
          : const [],
    );
  }

  static Future<void> show(bool active) async {
    if (!Platform.isAndroid) return;
    await _channel.invokeMethod<void>('show', active);
  }
}
