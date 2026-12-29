# Changelog

## 1.0.0-rc.2

- Open pairing directly from the Windows receiver, including when it is stopped or listening only on the PC.
- Remember the selected Windows adapter and save separate Wi-Fi and USB endpoints on Android.
- Keep QR and manual pairing available when the discovery port is occupied. Hide used or expired QR codes.

## 1.0.0-rc.1

- Prepared a production-signed ARM64 APK, portable Windows x64 receiver, and optional ETS2 telemetry package.
- Removed debug signing from Android release builds and documented production-key backup and debug-to-release migration.
- Avoided redundant Qt meter writes when the displayed values are unchanged.
- Compressed the Android home artwork for the optimized release APK.

## 0.2.1 cockpit and receiver redesign

- Updated the mobile graphite theme and made the ETS2 automatic cockpit the primary launch action. Retained alternate controller modes, calibration, layouts, and haptics.
- Reorganized the receiver into Overview, Controller, Pairing, Profiles, Settings, and Diagnostics. Added profile JSON transfer, adapter labels, live vJoy output, and an explicit system tray action where supported.
- Added a guided USB tethering mode that uses the existing authenticated controller transport and keeps reconnection on the selected wired endpoint.

## 0.2.0 gameplay test build

- Added Android QR scanning and Windows QR display. Pairing offers expire after two minutes and can be redeemed once.
- Added automatic PC discovery on the connection screen, saved trusted PCs, and pinned reconnection with private LAN rediscovery. Retained manual IPv4 and ticket pairing.
- Added actionable messages for changed PC identity, expired credentials, a busy receiver, and LAN or firewall failures.
- Reused the production sender’s UDP packet buffer for each session and skipped idle automatic-output work on the receiver. Controller, telemetry, and rendering retain separate scheduling.
- Added tests for pairing expiry and reuse, trust across Windows receiver restarts, and every legacy and automatic cockpit button through Dart sockets and the vJoy adapter using a simulated driver.
- Updated the Android and Windows gameplay instructions and the ETS2 Real Automatic binding guide.

## 0.1.0

- Added the Android cockpit, Windows Mock and vJoy backends, authenticated UDP input, motion steering, customizable controller layouts, and optional SCS telemetry.
- Added the ETS2 automatic cockpit with multi-turn steering, D/N/R with a brake interlock, and center-console camera control.
