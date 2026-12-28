import 'dart:async';

import 'package:flutter/foundation.dart';

enum DriveRange {
  drive('D'),
  neutral('N'),
  reverse('R');

  const DriveRange(this.label);
  final String label;
  String get wireName => 'range_$name';

  static DriveRange? fromGear(double? value) {
    if (value == null ||
        !value.isFinite ||
        value.abs() > 100 ||
        value % 1 != 0) {
      return null;
    }
    return value == 0 ? neutral : (value > 0 ? drive : reverse);
  }

  static DriveRange detent(double travel) =>
      values[(travel * 3).floor().clamp(0, 2)];
}

enum ShiftResult { sent, duplicate, brakeRequired, unavailable }

enum CameraPan {
  left('camera_left'),
  center('center'),
  right('camera_right');

  const CameraPan(this.wireName);
  final String wireName;

  static CameraPan fromDrag(double pixels) =>
      pixels < -12 ? left : (pixels > 12 ? right : center);
}

enum CabButton {
  horn('horn'),
  left('left_indicator'),
  right('right_indicator'),
  lights('headlights'),
  beams('high_beams'),
  hazards('hazards'),
  wipers('wipers'),
  cruise('cruise_control'),
  parking('parking_brake'),
  engine('engine'),
  camera('camera');

  const CabButton(this.wireName);
  final String wireName;

  bool get latched => switch (this) {
    CabButton.left ||
    CabButton.right ||
    CabButton.lights ||
    CabButton.beams ||
    CabButton.hazards ||
    CabButton.cruise ||
    CabButton.parking => true,
    _ => false,
  };
}

typedef AutoCommand = bool Function(String action, String target);

/// Discrete cockpit commands. Vehicle status is provided separately by ETS2.
class AutomaticInput extends ChangeNotifier {
  AutomaticInput(this._send);

  final AutoCommand _send;
  final _commandedButtons = <CabButton>{};
  DriveRange? _range;
  Timer? _shiftTimeout;
  CameraPan _pan = CameraPan.center;
  bool _horn = false;

  DriveRange? get range => _range;
  CameraPan get panDirection => _pan;
  DriveRange? leverPosition(DriveRange? confirmed) =>
      _shiftTimeout?.isActive == true ? _range : (confirmed ?? _range);
  bool commanded(CabButton button) =>
      button == CabButton.horn ? _horn : _commandedButtons.contains(button);

  ShiftResult select(
    DriveRange range, {
    bool interlock = false,
    double brake = 0,
    DriveRange? confirmed,
  }) {
    if (range == _range ||
        (range == confirmed && _shiftTimeout?.isActive != true)) {
      return ShiftResult.duplicate;
    }
    if (interlock && range != DriveRange.neutral && !(brake >= .15)) {
      return ShiftResult.brakeRequired;
    }
    if (!_send('select', range.wireName)) return ShiftResult.unavailable;
    _range = range;
    _shiftTimeout?.cancel();
    _shiftTimeout = Timer(const Duration(seconds: 2), notifyListeners);
    notifyListeners();
    return ShiftResult.sent;
  }

  void confirmRange(DriveRange? confirmed) {
    if (confirmed == null || confirmed != _range) return;
    _shiftTimeout?.cancel();
  }

  void pan(CameraPan direction) {
    if (_pan == direction) return;
    if (_send('pan', direction.wireName) || direction == CameraPan.center) {
      _pan = direction;
      notifyListeners();
    }
  }

  void press(CabButton button, {bool? current}) {
    if (button == CabButton.horn || !_send('pulse', button.wireName)) return;
    if (!button.latched) return;
    if (current ?? commanded(button)) {
      _commandedButtons.remove(button);
    } else {
      if (button == CabButton.left) _commandedButtons.remove(CabButton.right);
      if (button == CabButton.right) _commandedButtons.remove(CabButton.left);
      _commandedButtons.add(button);
    }
    notifyListeners();
  }

  void horn(bool down, {bool canceled = false}) {
    if (_horn == down) return;
    final sent = _send(
      down
          ? 'press'
          : canceled
          ? 'cancel'
          : 'release',
      CabButton.horn.wireName,
    );
    _horn = down && sent;
    notifyListeners();
  }

  void reset() {
    _shiftTimeout?.cancel();
    if (_range == null &&
        _commandedButtons.isEmpty &&
        !_horn &&
        _pan == CameraPan.center) {
      return;
    }
    _range = null;
    _commandedButtons.clear();
    _pan = CameraPan.center;
    _horn = false;
    notifyListeners();
  }

  @override
  void dispose() {
    _shiftTimeout?.cancel();
    super.dispose();
  }
}
