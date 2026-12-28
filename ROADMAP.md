# Roadmap

1. **Startup scaffold.** Create the Android project, installable Windows receiver, loopback listeners, and startup tests.
2. **Windows receiver.** Build the desktop monitor, implement versioned pairing and UDP input, and verify the mock joystick using the demo sender.
3. **Mobile transport.** Implement the versioned protocol in Flutter, verify it with the Dart client, and validate physical Android devices on a trusted LAN.
4. **Controller input.** Add touch and motion steering, neutral calibration, and configurable response. Validate motion steering on physical Android devices.
5. **vJoy and ETS2.** Implement vJoy output, configurable mappings, and Windows diagnostics. Verify real controller output and ETS2 bindings on a machine running the driver.
6. **Telemetry.** Expose ETS2 vehicle and navigation data through an optional SCS SDK plugin, separate stream, and mobile dashboard. Verify across ETS2 versions and Android devices.
7. **Controller layouts.** Edit and share validated mobile profiles, tune input response, and remap vJoy outputs for each driving session.
