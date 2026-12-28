# Controller layouts

Open **Controller layouts** from the Android home screen. Select a built-in template or a saved profile. **Truck simulator** includes a wheel, pedals, gear shifter and truck buttons. **Racing simulator** emphasizes the wheel and two pedals. **Generic gamepad** uses a touch joystick whose vertical travel controls accelerator and brake.

Drag a control to move it. Select a control to resize it from the lower-right corner or change its opacity and color. Use **Add control** to place another supported control in a free area. Before saving, move any overlapping controls apart so each can receive its own touches.

**Steering and pedal response** sets each profile’s steering mode, sensitivity and dead zone. Steering and each pedal have their own linear, progressive, or responsive curve. **Save and use** makes the draft the active profile. **Use saved layout** activates an existing profile without applying draft edits. **Restore default** selects the factory cockpit and keeps your saved profiles. The cockpit uses the selected geometry across screen sizes. The same geometry applies across the steering modes, and the main **Open cockpit** button uses the profile’s preferred mode.

Profiles stay in the app’s private Android storage. Under **Transfer profile**, choose **Export JSON file** or **Import JSON file** to use Android’s document picker. You can also copy or paste the JSON directly. Import opens a draft. Rename it if the destination already has that name, then use **Save and use**. Individual profiles and the local library are both version 1. The library is written to a staging file before replacing the previous save. Uninstalling DriveLink removes its private storage. [Android document picker](https://developer.android.com/training/data-storage/shared/documents-files).

## vJoy assignments

Leave profile overrides off to use the Windows receiver’s mappings. To override them, enable **Use this profile’s vJoy assignments** and set unique supported axes and button numbers. Use **Off** for unused axes and `0` for unused buttons. The receiver validates these against its acquired device, keeps its own device ID, axis inversions, and safe positions, and restores the desktop mappings when leaving the cockpit or disconnecting. A rejected assignment keeps driving inputs neutral and shows the reason in the cockpit. Update both apps to use mobile overrides. The [Windows vJoy guide](vjoy-windows.md) shows how to enable additional outputs and verify assignments with `joy.cpl`.

The editor is a separate screen and sends no live control gestures. In the cockpit, the same per-control pointer tracking handles simultaneous touches and cancellation at the saved positions.
