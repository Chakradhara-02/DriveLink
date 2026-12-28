# vJoy setup on Windows

DriveLink uses the x64 feeder SDK from BrunnerInnovation vJoy 2.2.2.0, which the publisher lists for Windows 10 and Windows 11. The receiver checks that the driver is enabled and that both the SDK and driver report the verified ABI version, `0x0222`, before acquiring a device. A Windows version label alone does not establish driver compatibility. [Signed vJoy 2.2.2.0 release](https://github.com/BrunnerInnovation/vJoy/releases/tag/v2.2.2.0) · [vJoy SDK report layout](https://github.com/BrunnerInnovation/vJoy/blob/v2.2.2.0/SDK/inc/public.h).

## Install and configure vJoy

1. On an x64 Windows PC, download `vJoySetup_v2.2.2.0_Win10_Win11.exe` from the signed release. Check the download's digital signature before running it. Keep Windows driver security settings enabled. If Windows rejects the driver, use a supported signed build. [Microsoft driver-signing guidance](https://learn.microsoft.com/en-us/windows-hardware/drivers/install/driver-signing).
2. Run the installer and include **Configure vJoy**. Restart Windows if prompted.
3. Open **Configure vJoy**, enable one device, and enable X, Y, Z, and Rz plus at least nine buttons for the default profile. Apply the changes. Device IDs in vJoy range from 1 to 16.
4. Open **Controller diagnostics** in DriveLink. Select **Refresh driver and devices** and check that the device is free. Close another feeder application if the device appears busy. If the driver is installed but the SDK cannot be found, repair the installation so its matching x64 `vJoyInterface.dll` is available in the vJoy installation directory.
5. On the **Mappings** tab, select **vJoy** and the desired device, then save. Start the receiver and pair the phone. **Mock (development)** is a separate output choice.

The default mappings are X for steering, Y for accelerator, Z for brake, and Rz for clutch. Button numbers 1–9 correspond to gear down, gear up, horn, left indicator, right indicator, headlights, parking brake, cruise control, and camera. A mapping set to **Off** consumes no axis or button. Axis ranges come from the selected device. The receiver sends each complete joystick report with the current axes and active buttons together.

**Safe input** is applied on disconnect, output reset, and normal shutdown before releasing ownership. It uses the mobile input scale before inversion. Steering runs from −100% to +100% and defaults to 0% (center). Pedals run from 0% to 100% and default to 0% (released). All buttons release on reset. If Windows removes the device or the driver rejects writes, DriveLink reports the error and stops the receiver. A failed driver write cannot guarantee that Windows received the safe report.

For a headless check, run the following commands from `pc_receiver` in the installed environment.

```powershell
.\.venv\Scripts\drivelink-receiver.exe --list-vjoy
.\.venv\Scripts\drivelink-receiver.exe --backend vjoy --device 1
```

Use `--vjoy-profile path\to\profile.json` to load custom mappings. Omitted fields keep their defaults. `null` disables an axis and `0` disables a button. Safe values in the file range from −1 to +1 for steering and 0 to 1 for pedals.

```json
{
  "device": 1,
  "axes": {
    "steering": {"axis": "X", "inverted": false, "safe": 0},
    "accelerator": {"axis": "Y", "inverted": true, "safe": 0}
  },
  "buttons": {"horn": 3}
}
```

## Verify and calibrate in Windows

1. With the vJoy backend running, use **Open Game Controllers** in **Controller diagnostics**, or press **Win+R** and run `joy.cpl`.
2. Select **vJoy Device**, open **Properties → Test**, and move steering and pedals together while holding a mapped button. Confirm that every assigned axis moves independently, the button lights while pressed, and steering centers when released. Disconnect the phone and check that the axes return to the configured safe positions and the button lights clear.
3. If an axis is offset or its usable travel is wrong, use **Properties → Settings → Calibrate** when Windows offers the wizard. Move each axis through its full travel and then recheck **Test**. If **Settings** is absent, use the **Test** tab and adjust the game's axis settings. [Windows calibration steps](https://learn.microsoft.com/en-us/answers/questions/4179580/how-do-you-calibrate-a-joystick-device-in-windows).

The DriveLink diagnostics show the last report accepted by the vJoy SDK. The **Test** tab shows what Windows sees.

## Bind the controls in Euro Truck Simulator 2

1. Enable the vJoy device before launching ETS2. With DriveLink running and the phone paired, open **Options → Controls** and choose the controller combination that includes **vJoy Device**. [Euro Truck Simulator 2 manual](https://cdn.cloudflare.steamstatic.com/steam/apps/227300/manuals/ETS2_manual_en.pdf).
2. Assign **Steering Axis**, **Acceleration Axis**, **Brake Axis**, and **Clutch Axis** by moving one corresponding DriveLink control at a time. Check that released pedals read as zero. Change axis direction in either DriveLink or ETS2 if necessary.
3. In **Keys & Buttons**, assign horn, lights, and sequential gear up/down by pressing the corresponding DriveLink controls. Use a transmission mode that accepts sequential shifts. Test the controls in a stationary truck before driving.

## Verification status

Automated receiver tests cover the SDK report layout, simultaneous mapped outputs, available axis ranges, device acquisition and release, and safe output after disconnect using an in-process test SDK. Windows 11 26H2 build 26300.10251 loaded the signed x64 SDK from the publisher's release. Its live probe reported that the vJoy driver was unavailable. Joystick movement in `joy.cpl` and ETS2 gameplay remain hardware verification steps for a machine running the driver.
