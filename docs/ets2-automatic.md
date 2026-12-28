# ETS2 automatic cockpit

Update both the Android app and the Windows receiver. Pair the phone as usual, then select **ETS2 automatic cockpit** from DriveLink’s home screen. The cockpit requests both landscape orientations, hides Android’s system bars, and keeps the display awake while in the foreground. On large screens where Android controls the orientation, rotate the device to use the three-column layout. [Android immersive mode](https://developer.android.com/develop/ui/views/layout/immersive).

The left wheel has an independent horn in the hub. The center shows speed, engine RPM, and fuel from the optional ETS2 telemetry plugin. Drag horizontally across the instruments and hold the offset to rotate the camera. Return to the starting position or lift your finger to stop. The **Camera** button still cycles camera views. The right panel has a three-position D/N/R lever and independent accelerator and brake pedals. [ETS2 telemetry plugin](ets2-telemetry.md).

## Wheel and shifter settings

- The touch wheel defaults to **900° lock to lock**, or 450° each side. Turn around the rim, lift and regrip to continue when auto-centering is off. Open **Cockpit settings** to set 180–900° travel, touch dead zone, sensitivity, damping, and auto-centering. Settings apply for the current app session.
- To steer by tilting, enable **Gyroscope steering**, hold the phone upright in the orientation you will drive in, and choose **Calibrate gyro → Set neutral**. The calibration page also controls tilt required for full lock, dead zone, sensitivity, smoothing, and inversion. Tilt commands still span the full vJoy steering axis.
- With the updated plugin, the idle touch wheel and gyro-mode wheel show the game’s effective steering when available. DriveLink falls back to the SDK’s raw steering and then to its local steering. The displayed angle is the reported fraction times half the configured lock-to-lock range. The SDK channels describe normalized steering, so the angle is an approximation. A finger turning the rim gets local visual response immediately. Telemetry only changes the animation.
- Drag the lever to a detent and release to select it. You can also tap a detent. Hold at least **15% brake** when selecting Drive or Reverse with the brake interlock enabled. Neutral is always available. The `ETS2` readout shows the gear reported on the truck dashboard, with the SDK engine gear as a fallback. The lever previews the command while waiting for confirmation and follows the reported range afterward. With no gear telemetry it keeps the last requested position.

## Configure vJoy and ETS2

Use **Configure vJoy** to enable **X**, **Y**, and **Z** and at least **16 buttons** on the receiver’s device. On a device with 14 or 15 buttons, disable **Camera swipe** in Cockpit settings to use the standard 14-button map. If you also use a profile with clutch, leave **Rz** enabled. Restart the receiver after changing the device configuration. The mobile mapping applies to the current paired session and keeps the receiver’s device ID, inversion and safe axis settings. The Mock backend accepts either map. [Configure vJoy](vjoy-windows.md).

In ETS2, choose **Keyboard + vJoy Device**, steering wheel as the controller subtype, and **Real Automatic** under **Options → Controls**. Move each phone input individually while binding the steering axis to **X**, acceleration to **Y**, and brake to **Z**. Check that the wheel centers, full left and right reach the ends, and released pedals read zero. Start with linear steering and little or no in-game axis dead zone if you are tuning those in DriveLink. [ETS2 controls manual](https://cdn.cloudflare.steamstatic.com/steam/apps/227300/manuals/ETS2_manual_en.pdf#page=9).

In **Keys & Buttons**, assign the vJoy inputs to the corresponding actions. ETS2 can show zero-based button labels in some views. Press the indicated phone control to bind it.

| vJoy button | Controller and ETS2 action |
| ---: | --- |
| 1 | D / automatic drive |
| 2 | R / automatic reverse |
| 3 | Horn |
| 4 / 5 | Left / right indicator |
| 6 | Light modes |
| 7 | Parking brake |
| 8 | Cruise control |
| 9 | Next camera |
| 10 | N / neutral |
| 11 | High beams |
| 12 | Hazard warning |
| 13 | Cycle wipers |
| 14 | Start/stop engine |
| 15 | Rotate camera left (`camleft`) |
| 16 | Rotate camera right (`camright`) |

Bind D, N, and R to the dedicated range actions `geardrive`, `gear0`, and `gearreverse`, then test while stationary with the parking brake engaged. If a previous shifter produces unwanted actions, clear conflicting bindings for the same buttons. Bind camera buttons to continuous rotation left and right, the actions commonly assigned to numpad 4 and 6. For a game version that does not list these actions in the menu, the `camleft` and `camright` mixes in that ETS2 profile’s `controls.sii` are the corresponding actions. If configuring a mix manually, back up the profile and append the vJoy button expression copied from another working binding for the same device. [SCS automatic selector positions](https://modding.scssoft.com/wiki/Documentation/Engine/Truck_Interior_Animations_and_IDs), [SCS advanced input configuration](https://modding.scssoft.com/wiki/Documentation/Engine/Advanced_input_configuration).

The horn follows press and release. The receiver holds even a quick completed tap long enough for the game to sample it. The other dashboard actions send a momentary joystick pulse because ETS2 toggles or cycles them on press. The dash uses real vehicle states when telemetry is available and displays local selections for toggle controls otherwise. Wipers and camera send one pulse per completed tap. D/N/R holds one position output until a different range is selected or the controls reset.

Leaving the cockpit, backgrounding the app, or breaking the connection releases all maintained outputs and clears its pending pulses. On reconnect, choose a range again. Releasing the output does not change a transmission range already latched by ETS2. Braking and accelerator contacts remain independent of horn and steering contacts.
