# DriveLink architecture

## Current Windows receiver

The PySide6 desktop window owns presentation, port preferences, and server controls. A worker thread runs the asyncio receiver and publishes immutable snapshots through a synchronized store. A Qt timer reads those snapshots and drains a bounded diagnostic queue on the UI thread. The CLI uses the same receiver independently of Qt.

TLS over TCP carries pairing, rate configuration, RTT probes, and reliable gear commands. Binary UDP snapshots are authenticated with a per-session HMAC key. The receiver binds to IPv4 loopback by default. LAN mode binds control and input to an explicitly selected private address. The receiver validates inputs, tracks accepted packets over a rolling second, and resets the selected controller backend after disconnect, heartbeat failure, input timeout, or stop. A partial startup releases bound sockets.

The Flutter transport owns discovery, pinned TLS, snapshot scheduling, latency measurement, and reconnection. It samples the controller model through a callback and sends a neutral state after clearing input during a connection change. Widgets submit controller actions and receive status through the application composition root.

The Windows launcher stores a stable TLS identity and trust key in per-user storage. Its QR UI issues one short-lived offer at a time. The phone scans the endpoint and certificate pin, pairs inside TLS, then stores only the trusted connection credential in Android’s app-private no-backup directory. Discovery can suggest an updated address for a trusted pin. TLS still verifies the presented receiver certificate before sending credentials.

Continuous input uses monotonic deadlines and skips expired transmission slots. Each session reuses a fixed input packet buffer and its field views. Outside active gameplay the app uses a 10 Hz neutral stream to retain the session. The cockpit updates each control’s visuals independently of the input state and button-edge transmissions.

## Target component boundaries

```mermaid
flowchart LR
    subgraph Android
        UI[Flutter UI]
        Sensors[Android sensor adapter]
        Model[Controller state and calibration]
        Client[Pairing and input transport]
        Sensors --> Model
        UI --> Model
        Model --> Client
    end
    subgraph Windows
        TCP[TCP pairing and configuration]
        UDP[UDP input ingest]
        Session[Session and input validation]
        Mapper[Game input mapping]
        VJoy[vJoy adapter]
        TCP --> Session
        UDP --> Session
        Session --> Mapper --> VJoy
    end
    Client -->|TCP| TCP
    Client -->|UDP| UDP
    VJoy --> ETS2[Euro Truck Simulator 2]
    ETS2 -.->|SDK callbacks| Bridge[SCS Telemetry SDK plugin]
    Bridge -.->|Local shared memory| Telemetry[Telemetry adapter]
    Telemetry -.->|Dedicated TLS socket| Dashboard[Flutter dashboard]
```

The mobile controller model represents steering and joystick axes as signed normalized values and pedals as unsigned normalized values. The wireless session samples whichever of the three steering modes is active. Motion steering reads Android accelerometer and gyroscope timestamps through `sensors_plus`, while a Flutter platform channel reports Android display rotation. Its complementary filter integrates the three-axis gyroscope and corrects the up vector from trustworthy gravity samples. Calibration and response shaping run independently of widgets. Stale input, backgrounding, and display rotation return the motion output to neutral.

Each touch control owns one pointer and submits positions or button transitions to the controller model. Visual interpolation follows the model. Button edges and safety resets trigger immediate UDP snapshots in addition to the regular stream. App lifecycle and connection resets invalidate in-progress pointers so a stale drag cannot reapply input.

Controller profiles store normalized, non-overlapping cockpit rectangles, appearance, response settings, and optional vJoy assignments. The Android editor persists validated drafts in app-private storage. Editor gestures never reach the input model. The cockpit uses the same controls at the saved positions and applies response settings at entry.

The receiver uses a `ControllerBackend` interface for vJoy and Mock output. The vJoy adapter owns acquisition, range discovery, atomic writes, gear pulses, safe-state writes, and release on the receiver worker. Its profile maps controller inputs to available axes and buttons, with per-axis inversion and safe input. Diagnostics can enumerate devices while the server is stopped and read the latest successful report from the snapshot store while it is running.

Optional mobile assignments use a reliable session control command with a UDP sequence cutoff. The mobile transport sends neutral snapshots until the receiver acknowledges the mapping. The receiver validates output capabilities and clears current values and gear pulses before accepting new assignments. The underlying input packet layout is unchanged.

The ETS2 automatic cockpit reuses the touch input model, analog widgets and telemetry stream. It applies a session-only vJoy profile with separate D/N/R outputs and routes its digital commands through the paired TLS control socket. The receiver merges held outputs and short, bounded pulses with the latest analog state before writing vJoy. The automatic session ignores the legacy UDP button mask and clutch and clears the digital state on interruption.

The cockpit sets the touch wheel’s lock-to-lock range independently of its normalized steering output. Its transport samples damped touch input or the existing calibrated motion model. The wheel animation independently follows the optional SDK steering fraction outside an active touch drag. The detented lever checks the current mobile brake before committing a range and uses the SDK’s displayed gear for visual confirmation. Camera pan uses two optional maintained vJoy buttons on the reliable socket. Telemetry does not drive any axis or button output.

The optional x64 SCS SDK plugin publishes coherent telemetry snapshots through a Windows session-local mapping. The receiver samples that mapping off the network event loop. It sends snapshots on a separate authenticated TLS connection when Android subscribes. Source and socket errors are contained within telemetry.

The phone also subscribes during gameplay when a cockpit dashboard or haptic feedback uses telemetry. A pure event detector tracks fresh samples. The haptic service arbitrates local and telemetry events with priority and cooldowns, then sends bounded, finite waveforms to Android. No telemetry or haptic callback writes controller state or runs inside the input sender.

See the [wire protocol specification](protocol/SPECIFICATION.md).
