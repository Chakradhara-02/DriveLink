# Working on DriveLink

- Read [ARCHITECTURE.md](ARCHITECTURE.md), [ROADMAP.md](ROADMAP.md), and [protocol/README.md](protocol/README.md) before changing component boundaries or transport behavior.
- Keep Flutter widgets independent of sockets and sensor APIs. Future sensor adapters should emit data for a pure controller state model. Keep axis calibration and filtering testable without an Android device.
- Keep socket handling, protocol parsing, and Windows device output independent on the receiver. Future vJoy calls belong in a Windows adapter behind a virtual joystick interface.
- Keep the receiver bound to loopback during the scaffold. Prioritize pairing and session validation before enabling LAN traffic.
- Verify supported toolchain versions before upgrading dependencies. Keep `pubspec.lock` and `uv.lock` current. Do not commit build outputs, generated local SDK paths, device logs, or native driver binaries.
- For Flutter changes, run `dart format`, `flutter analyze`, and `flutter test` from `mobile_app`. For receiver changes, run `python -m unittest discover -s tests -v` in an installed receiver environment from `pc_receiver`.
- Update the protocol documentation and both implementations together when introducing a wire format. Include shared fixtures for message validation and malformed inputs.
