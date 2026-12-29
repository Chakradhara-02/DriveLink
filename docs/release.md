# DriveLink release process

DriveLink ships as a signed Android APK for ARM64 phones, a portable Windows x64 receiver, and an optional ETS2 telemetry plugin. The Android package uses production signing. The portable Windows executable is unsigned. vJoy is installed separately with its own signed driver. No packaging step installs the driver or changes ETS2.

## Build and sign Android

Use the locked Flutter dependencies and Android SDK Build Tools 36.0.0. From the repository root in PowerShell:

```powershell
Set-Location mobile_app
flutter pub get --enforce-lockfile
flutter analyze --no-pub
flutter test --no-pub
flutter build apk --release --split-per-abi --target-platform android-arm64 --no-pub
.\tool\sign_release.ps1 `
  -UnsignedApk build/app/outputs/flutter-apk/app-arm64-v8a-release.apk `
  -OutputApk ../build/release/DriveLink-1.0.0-rc.1-Android-arm64.apk
```

The owner’s signing materials live under `%LOCALAPPDATA%\DriveLink\Signing`. The production PKCS#12 file and its password are required for future updates. The XML password backup created on this computer is encrypted for the current Windows account and computer. Back up the keystore and retain its password separately in a secure backup that can be restored on another PC. Keep both outside the repository and release downloads.

Android verifies the app signer during an update. The previous GitHub test builds were signed with the debug key and cannot be upgraded in place to this production-signed build. Export any controller profiles you want to keep from DriveLink before removing a debug build. Install the release APK on a clean device or after removing the debug build, then import your profiles and pair again.

## Package Windows

Use 64-bit Python 3.13 on Windows. The portable build is checked launchable before it is zipped. Run from the repository root:

```powershell
Set-Location pc_receiver
uv sync --locked --python 3.13 --extra desktop --extra package
uv run --locked --extra desktop python -m unittest discover -s tests -v
.\release\build-portable.ps1 -Version '1.0.0-rc.1'
```

Extract the ZIP before starting **DriveLink Receiver.exe**. Keep the `_internal` folder alongside the executable. To add live game telemetry, use the optional plugin and the matching installer directions. [ETS2 telemetry setup](ets2-telemetry.md).

## Before promoting a candidate

- Verify a clean production-signed install and an update signed by the same identity. Check camera pairing, trusted reconnect and Wi-Fi and USB watchdog resets on physical devices.
- Check full automatic vJoy output on Windows 10 and 11 where supported. Configure 16 buttons, or 14 with camera swipe disabled. Verify the axes in `joy.cpl` and the bindings in ETS2 in a stationary truck first. [ETS2 mappings](ets2-automatic.md).
- Load the telemetry plugin inside ETS2 and confirm live dashboard, pause behavior and vibration on a phone. Assess input cadence, rendering and battery on physical hardware. Keep loopback benchmarks labeled separately.
- Publish the assets with checksums and keep the release marked as a prerelease until these checks pass.
