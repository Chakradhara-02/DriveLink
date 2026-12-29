# DriveLink

DriveLink is an Android-to-Windows wireless controller project for steering, joystick, and pedal input. Euro Truck Simulator 2 is the first target.

## Install on Android

Scan with your phone’s camera to download the signed **DriveLink 1.0.0-rc.2 Android APK** directly from GitHub. It supports ARM64 phones running Android 7.0 or later. If you have a debug build installed, export any controller profiles you want to keep before removing it. [Installation and signing notes](docs/release.md).

[![Scan to download DriveLink for Android](docs/install-qr.png)](https://github.com/Chakradhara-02/DriveLink/releases/download/v1.0.0-rc.2/DriveLink-1.0.0-rc.2-Android-arm64.apk)

[View the Windows receiver and all release downloads](https://github.com/Chakradhara-02/DriveLink/releases/tag/v1.0.0-rc.2)

The Android app finds receivers when you open **PC connection**. Pair by scanning the Windows receiver’s expiring QR code or by entering its IPv4 address, TCP port, and pairing ticket. After the first successful pairing, tap the trusted PC to connect again. DriveLink retries interrupted connections and clears active controls when a session ends. Controller input uses vJoy or the Mock backend. [Windows vJoy guide](docs/vjoy-windows.md).

**USB tethering** is available in PC connection. Use the Windows USB network adapter’s private IPv4 address or scan the QR after binding the receiver to that adapter. [USB setup](docs/device-testing.md#connect-over-usb-tethering).

The [ETS2 telemetry guide](docs/ets2-telemetry.md) covers building the optional SCS SDK plugin and opening the live dashboard.

The [controller layout guide](docs/controller-layouts.md) covers editing, saving, sharing, and assigning vJoy outputs from Android.

The [ETS2 automatic cockpit guide](docs/ets2-automatic.md) lists the vJoy and game bindings for the landscape D/N/R controller.

The [performance report](PERFORMANCE_REPORT.md) includes a reproducible transport benchmark and Android profiling commands.

## Run the Android app

Use Flutter 3.50.4 with its bundled Dart 3.14.4, Android Studio's JDK 21, and the Android SDK. Configure an emulator or connect a device with USB debugging enabled. Run these commands from the repository root. See the [toolchain notes](docs/toolchain.md) for build requirements.

```powershell
Set-Location mobile_app
flutter pub get --enforce-lockfile
flutter devices
flutter run
```

If multiple targets appear, pass `-d <device-id>` to `flutter run`.

```powershell
flutter analyze
flutter test
flutter build apk --debug
```

The installable test build is written to `mobile_app\build\app\outputs\flutter-apk\app-debug.apk`. It is debug-signed. Use a profile build to measure frame rate on a physical phone. [Device testing guide](docs/device-testing.md).

## Run the Windows receiver

For the portable build, download the **Windows x64 ZIP** from the release, extract the whole archive, and run **DriveLink Receiver.exe**. The portable build includes the receiver’s dependencies. vJoy and the optional ETS2 telemetry plugin are separate. [Windows package and release checks](docs/release.md).

Use 64-bit CPython 3.12–3.14 on Windows. These PowerShell commands use `uv` and install the locked desktop dependencies, including PySide6 and the QR renderer. Close an older DriveLink receiver before updating its environment.

```powershell
Set-Location pc_receiver
uv sync --locked --python 3.13 --extra desktop
uv run --locked --extra desktop drivelink-receiver-ui
```

Choose the output backend under **Controller diagnostics**, then set the TCP and UDP ports and select **Start server**. The defaults are TCP `48100` and UDP `48101`, bound to `127.0.0.1`. Discovery uses UDP `48102`. To exercise the receiver without Android, open another PowerShell window in `pc_receiver`, run the demo sender, and enter the current full ticket from **Copy pairing ticket**. Each server start generates a new manual pairing code. The Mock backend works without a driver.

```powershell
uv run --locked --extra desktop python -m drivelink_receiver.demo_client --tcp-port 48100
```

In Windows DriveLink Receiver, open **Pairing** and select **Show pairing QR**. If prompted, select the private adapter that connects to your phone in **Settings**, then return to Pairing. If the receiver is already running in local-only mode, select **Switch to LAN and show QR**. On Android, open **PC connection**, choose Wi-Fi or USB tethering, and select **Scan pairing QR**. A pairing QR code expires after two minutes and can be used once. Use **Copy pairing ticket** and the displayed PC address if the camera is unavailable. Trusted connections are saved separately for Wi-Fi and USB and remain valid for up to 90 days from pairing. Allow Windows Firewall access on private networks only and keep router port forwarding disabled.

For headless LAN operation, replace the example address with the PC’s actual private IPv4 address. The manual pairing ticket appears in the terminal.

```powershell
$pcIPv4 = '192.168.1.25'
uv run --locked --extra desktop drivelink-receiver --allow-lan --lan-address $pcIPv4 --backend mock --tcp-port 48100 --udp-port 48101
uv run --locked --extra desktop drivelink-receiver --allow-lan --lan-address $pcIPv4 --backend vjoy --device 1 --tcp-port 48100 --udp-port 48101
```

Run one receiver at a time. For the automatic cockpit, configure vJoy with X, Y and Z and 16 buttons, or 14 buttons with camera swipe disabled. Bind ETS2 Real Automatic drive, neutral, and reverse to 1, 10, and 2. [Full ETS2 control mapping](docs/ets2-automatic.md).

Run the receiver tests from `pc_receiver`.

```powershell
uv run --locked --extra desktop python -m unittest discover -s tests -v
```

To include the Dart-to-Python socket tests and the full controller-to-vJoy report matrix, run `flutter pub get --enforce-lockfile` in `mobile_app`, then set `DRIVELINK_DART` to your Flutter SDK’s `bin\cache\dart-sdk\bin\dart.exe` before running the receiver test command. The matrix uses the production vJoy adapter with a simulated driver. [Wire specification](protocol/SPECIFICATION.md) · [Changelog](CHANGELOG.md).

## Repository

| Directory | Contents |
| --- | --- |
| [mobile_app](mobile_app/) | Android Flutter application |
| [pc_receiver](pc_receiver/) | PySide6 receiver, demo sender, and tests |
| [protocol](protocol/) | Receiver wire format and shared fixtures |
| [docs](docs/) | Toolchain and additional project documentation |

See [architecture](ARCHITECTURE.md), [roadmap](ROADMAP.md), and [contribution guidance](AGENTS.md).
