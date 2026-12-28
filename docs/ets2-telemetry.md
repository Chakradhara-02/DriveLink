# ETS2 live telemetry on Windows

## Build and install the plugin

Use a Windows x64 C++17 compiler (Visual Studio 2022 with Desktop development with C++, or MinGW-w64), CMake 3.20 or newer, and the official [SCS Telemetry SDK 1.17](https://modding.scssoft.com/wiki/Documentation/Engine/SDK/Telemetry). Download and extract the SDK separately. The DriveLink plugin uses Telemetry API 1.01 from that SDK. The receiver and Android app do not require the SDK to build or to work as a controller.

From the repository root, use PowerShell and set the SDK path to the extracted directory containing `include` and `sdk_license.txt`.

```powershell
$sdk = 'C:\path\to\extracted-scs-sdk'
cmake -S pc_receiver/telemetry_plugin -B pc_receiver/telemetry_plugin/build `
  -G 'Visual Studio 17 2022' -A x64 "-DSCS_SDK_ROOT=$sdk"
cmake --build pc_receiver/telemetry_plugin/build --config Release
```

Close ETS2. In the game's installation directory, create `bin\win_x64\plugins` if needed and copy `pc_receiver\telemetry_plugin\build\Release\drivelink_telemetry.dll` there. If distributing the built DLL, include the SDK's `sdk_license.txt`. This installs an add-on through ETS2's plugin directory. To uninstall, close the game and remove that DLL. The game executable and assets require no changes.

Start the updated Windows receiver in LAN mode and pair with the updated DriveLink app. Open **Live telemetry** from the home screen, then load a truck in ETS2. The game may display a prompt about SDK plugins. To check whether DriveLink loaded, look for `DriveLink telemetry bridge ready` in `Documents\Euro Truck Simulator 2\game.log.txt`.

## Dashboard behavior

- **ETS2 live** shows the current sample. **ETS2 paused** is driven by the SDK event. The dashboard clears live values while paused. After a previously observed SDK mapping disappears, the dashboard shows **ETS2 closed**. A missing plugin or a game that has never been observed shows **ETS2 telemetry unavailable**. A stale or unreadable mapping shows **Telemetry interrupted**. An unpaired or interrupted dashboard socket shows **Telemetry disconnected**.
- Engine temperature is coolant temperature. Indicators show their enabled state. Headlights report low and high beam independently. Cruise uses the SDK set speed, which is zero when cruise is off.
- The updated bridge uses the SDK’s `truck.effective.steering` and `truck.input.steering` channels, each signed and normalized with counterclockwise positive. `truck.displayed.gear` is a signed dashboard reading. The automatic cockpit uses these fields for visual synchronization. Older bridge DLLs keep supplying the original telemetry fields.
- The SDK reports component wear. DriveLink shows the maximum reported component wear for the truck and, when attached, the first trailer. These figures may differ from the game's aggregate damage display. An incomplete component set is unavailable.
- Navigation shows remaining distance, travel time and posted speed limit when the Route Advisor supplies them. DriveLink omits the distance and time pair when neither indicates a route, and omits an unset speed limit.
- **Imperial** uses mph, miles, US gallons and °F. **Metric** uses km/h, kilometres, litres and °C. An em dash marks a missing field. Zero and off remain valid values.

Telemetry uses a dedicated TLS socket on the same receiver TCP port. The control socket and UDP input stream stay independent. The plugin writes through Windows session-local shared memory, so run the game and receiver in the same Windows sign-in session.

## Event-driven haptics

Rebuild and replace the DriveLink DLL to get the current telemetry bridge. The dashboard shows the SCS controls configuration’s shifter type when supplied. Older DLLs still provide their supported fields. An em dash indicates an unavailable reading.

Open **Haptic settings** from the phone’s home toolbar to set a session-wide intensity and enable effects individually. Surface jolts and high RPM are off by default. Android reports whether the motor supports amplitude control. Devices with a fixed-strength motor use timed pulses for discrete events, and devices with no motor stay silent. Backgrounding cancels any active waveform.

| Effect | Source |
| --- | --- |
| Button | Local accepted touch. |
| Gear shift | Change in SDK dashboard gear, or SDK engine gear when dashboard gear is unavailable. Without gear telemetry, a local accepted shift gives a mechanical cue. |
| Engine start and stop | Rising and falling edges of the SDK engine-enabled flag. |
| Impact | Inferred from a sudden increase in reported cabin/chassis or attached trailer wear. Strength scales with the size of the increase. Impacts that leave the reported wear unchanged may go undetected. |
| Hard braking | Inferred from strong effective brake input coinciding with a speed decrease. |
| ABS | SDK 1.17 does not expose an ABS-active channel. Hard braking does not establish that ABS activated. |
| Surface jolt and high RPM | Optional cues based on a sharp change in the SDK’s vehicle-space vertical acceleration or an RPM threshold crossing while the engine is on. Surface jolts can also occur during maneuvers or impacts. |
| Connection loss | Control link changes from connected to retrying. Manual disconnect is quiet. |

The receiver samples telemetry at approximately 10 Hz. The phone compares consecutive fresh samples, rearms effects with hysteresis, and clears baselines on pause or interruption. A higher-priority effect can interrupt a lower-priority one. Each effect has a cooldown, and each Android waveform ends on its own. [SCS Telemetry SDK](https://modding.scssoft.com/wiki/Documentation/Engine/SDK/Telemetry), [Android vibration effects](https://developer.android.com/reference/android/os/VibrationEffect).

The automated fixtures cover repeated samples, gear and engine transitions, damage, hard braking, pause and stale data. On a physical phone, verify motor strength and timing, settings, background cancellation, and the network loss warning. Confirm the inferred cues in ETS2 and tune thresholds against gameplay before relying on them. Very short events can fall between telemetry samples.

## Fixture tests

The receiver and Flutter test suites share a [simulated ETS2 snapshot](../protocol/fixtures/telemetry-v1.json). The tests cover unit conversions, missing channels, pause and stale states, token validation, and running the controller while a Dart client receives telemetry. Run the [receiver and Flutter test commands](../README.md) with the Dart executable configured to include the cross-platform integration test.
