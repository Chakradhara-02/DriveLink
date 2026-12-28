# DriveLink for Android

`lib/main.dart` launches the app. The screens in `lib/presentation` use the controller model through `lib/drivelink_app.dart`. The shared Dart client in `lib/network` handles discovery, pairing, input streaming, and reconnection. The receiver integration test exercises that client through `tool/receiver_integration.dart`.

See the [project README](../README.md#run-the-android-app) for setup, pairing, and verification commands and the [wire specification](../protocol/SPECIFICATION.md) for compatibility.

## Motion steering

Choose **Gyroscope steering** on the home screen. Open **Steering calibration**, hold the phone upright in your driving position, and tap **Set neutral**. Hold still until neutral is captured. The screen shows raw accelerometer tilt, fused tilt, and the normalized output. The preview keeps wireless steering centered while you tune the controls.

Use either landscape orientation. Lock the display in that orientation if Android auto-rotation reacts to wide turns. After the screen rotates, calibrate again. **Full-lock tilt** is the angle from neutral needed for maximum steering in either direction. Adjust dead zone, sensitivity, smoothing, response curve, or inversion on the same screen. Settings and neutral are retained for the current app session. **Touch steering wheel** and **Touch joystick** are available from the home screen.

The app uses accelerometer-only steering if the gyroscope is missing or stops reporting. Hold the device upright enough for gravity to project onto the display plane. Steering returns to neutral if sensor data is stale or the app is backgrounded.

## Touch driving

The wheel, joystick, accelerator, brake, and clutch each track their own finger. Pedal travel comes from vertical touch position. Drag up for more input and lift to release. Joystick X controls steering, while forward and backward provide accelerator and brake input. If a physical pedal and the joystick address the same pedal, the higher input is used.

Open **Driving controls** in the cockpit to adjust each pedal's sensitivity, the touch steering response curve, or steering auto-centering. These settings stay active for the current app session. When auto-centering is off, a normal release holds the steering position, and **Center steering** clears it. Cancellation and backgrounding always return steering to neutral.

The gear shifter sends relative up and down commands. Horn and camera are held only while pressed. Lights, indicators, parking brake, and cruise control toggle on a completed tap. The controller sends button transitions and neutral safety resets immediately over UDP and continues regular state snapshots at the configured rate. Gear shifts use the receiver's existing reliable TCP channel.
