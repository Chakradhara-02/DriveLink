# Physical Android device testing

## Install the debug APK

From the repository root, with Flutter 3.50.4 and Android SDK Platform-Tools on `PATH`, run the following in PowerShell. Enable USB debugging on the phone and approve the computer when prompted.

```powershell
Set-Location mobile_app
flutter pub get --enforce-lockfile
flutter build apk --debug --no-pub
adb devices -l
adb install -r .\build\app\outputs\flutter-apk\app-debug.apk
```

The APK targets Android API 36 and requires API 24 or later. The main manifest declares `android.permission.INTERNET` for the app's TCP and UDP sockets, including IPv4 broadcast discovery. Android grants local network access through this permission at the current target SDK under default device settings. [Android local network permission](https://developer.android.com/privacy-and-security/local-network-permission).

## Start the Windows receiver and pair

Use 64-bit Python 3.12–3.14 and `uv`. Run these commands in a new PowerShell window from the repository root.

```powershell
Set-Location pc_receiver
uv sync --locked --extra desktop
.\.venv\Scripts\drivelink-receiver-ui.exe
```

1. Put the phone and PC on the same trusted LAN. In the receiver, enable **Allow LAN connections**, choose the PC's private IPv4 interface, and click **Start server**. The default ports are TCP `48100`, UDP `48101` for inputs, and UDP `48102` for discovery. If Windows Firewall prompts, allow the receiver on private networks only.
2. In the app, tap the connection status to start discovery automatically. If the PC does not appear, check private-network firewall access and use the PC’s IPv4 address and TCP port as a fallback. Guest Wi-Fi or a hotspot may isolate devices even when they show the same network name.
3. Select **Show pairing QR** on the receiver and **Scan pairing QR** on the phone. If camera access is unavailable, choose **Copy pairing ticket** on Windows, transfer it directly, and paste it into the phone’s manual pairing form. After pairing, tap the saved PC to reconnect. If saved trust expires, pair again with a fresh QR or manual ticket.
4. Start with **Mock (development)** to verify pairing, packet rate, latency, and the live input monitor. Try steering while pressing both pedals and a button. Test neutral calibration and left/right motion steering. Background the app and disconnect Wi-Fi separately, then check that the receiver clears the inputs.

## Verify vJoy and ETS2

Follow the [Windows vJoy guide](vjoy-windows.md) to install the signed driver, configure a device, select the **vJoy** backend, and test and calibrate it in `joy.cpl`. The default profile maps steering to X, accelerator to Y, brake to Z, and clutch to Rz. In ETS2, select the vJoy device under **Options → Controls**, bind those axes individually, then assign buttons under **Keys & Buttons**. Test simultaneous inputs and disconnect reset in Windows before checking the bindings in a stationary truck.

## Connect over USB tethering

1. Plug in the Android phone using a data cable. On the phone, turn on **USB tethering** under hotspot or tethering settings. Windows should show a new Ethernet adapter. File Transfer or charging alone does not create that adapter. USB debugging is optional and is used only for APK installation or development.
2. If the receiver is already listening on Wi-Fi, stop it from **Overview**. In **Settings**, choose **Refresh interfaces**, enable **Allow LAN connections**, and select the USB Ethernet adapter by name. Open **Pairing** and select **Show pairing QR**. Windows remembers the selected adapter after a successful LAN start.
3. On Android, open **PC connection → USB tethering**. Scan the QR from **Pairing**, or enter the Windows USB adapter’s private IPv4 address and TCP port and paste the copied pairing ticket. Tap the saved USB PC to reconnect. If Windows assigns the USB adapter a new address, restart the receiver and scan a fresh QR. USB mode retries the last selected address.
4. For a wired-only test, disconnect Wi-Fi from the phone after Android has established the USB tether. Start with Mock, check steering and pedals, then unplug the cable and confirm the receiver returns to neutral. If Windows shows no USB Ethernet adapter, re-enable USB tethering after reconnecting the cable and check the phone’s USB settings and Windows Device Manager.

The cable carries the same pinned TLS pairing and authenticated UDP input as Wi-Fi, over the private IP link created by Android tethering. Carrier, device and Windows driver support vary. The app does not enable tethering itself.

The 0.2.1 wired smoke test used an Android 11 phone and Windows Remote NDIS. A receiver bound only to the USB adapter received steering, both pedals and the horn through the Mock backend. The cockpit displayed a 9 ms round-trip latency in the captured sample, and stopping the receiver put the phone into its reconnect state. Real vJoy and ETS2 over USB still need a gameplay test.
