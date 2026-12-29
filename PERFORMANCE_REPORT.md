# DriveLink performance and reliability audit

## 1.0.0-rc.1 release verification

Six-second Windows IPv4 loopback runs on the same Ryzen 5 7535HS used the Mock backend. The Dart sender configured at 60 Hz applied **59.30 updates/s** with **0% loss**, **22 ms p95 TLS RTT**, and **149.9 µs p95 receiver processing**. The receiver used **2.60% of one logical core** in that run. The same client applied **10.04 updates/s** idle, with **0.96% of one logical core**. These short runs included background build and emulator activity and do not establish handheld frame rate or game latency.

Simulated UDP loss and jitter reduced the applied rate to **44.46 updates/s**. The separate outage case reset after **1.50 s** and the benchmark client reconnected after **1.82 s**. The release dashboard skips identical Qt meter writes. The Android home artwork moved from a 2.19 MB PNG to a 178 KB WebP. The production APK uses an ARM64-only AOT build with Flutter icon tree shaking.

## 0.2.0 gameplay test follow-up

A five-second Windows loopback run on an AMD Ryzen 5 7535HS used the production Dart sender at a configured 60 Hz and the Mock backend. The receiver accepted all 296 packets at **59.24 Hz**. TLS probe RTT was **2 ms median** and **12 ms p95**. Inter-arrival time was **24.89 ms p95**, processing was **142 µs p95**, and receiver CPU use averaged **1.88% of one logical core**. Peak receiver RSS was **40.33 MiB**. Idle updates averaged **10.01 Hz**.

With 35 ms base delay, ±20 ms jitter, and an 8% configured drop rate, 28 of 300 attempts were dropped by the simulator and 49 were discarded as reordered. The receiver applied **44.45 Hz**. A separate run rejected all 370 injected invalid packets and accepted all 299 valid packets. The UDP outage reset outputs after **1.51 s** and the simulated client paired again after **1.83 s**. Handset frame rate and gameplay latency still require profiling over a working private Wi-Fi connection.

A separate five-second loopback smoke test used the installed Windows vJoy driver 2.2.2 and its eight-button device with the legacy camera binding disabled in the test profile. The receiver accepted 298 updates at **59.56 Hz**, with **295 µs p95** processing, and reported neutral after shutdown. The automated 16-button coverage uses a simulated driver. The installed device needs more buttons for the full automatic cockpit.

Measured December 28, 2026. The targets were around 60 Hz or higher for supported input paths, smooth 60 FPS on capable Android hardware, low latency on a healthy LAN, and low receiver CPU use. They are acceptance goals for each device and network combination.

## Test conditions

- Windows laptop model 82SB with an AMD Ryzen 5 7535HS (6 cores, 12 logical processors), 19.7 GiB usable RAM, and Windows 11 26H2 build 26300.10251.
- Python 3.14.2 x64, Flutter 3.50.4, and bundled Dart 3.14.4. The receiver ran in a separate process with optional timing enabled. The Qt window and ETS2 were outside the network benchmark. Dart and Python clients ran on the same host over real IPv4 loopback UDP and pinned TLS sockets.
- Mock runs used eight seconds of active input per row, one run per condition. The real vJoy run used ten seconds, x64 driver and SDK 2.2.2.0, device 1, and the usual four axes. The camera binding was off to match the device’s eight configured buttons. ETS2 was closed during this run.
- The impairment seed was `6401`. The degraded path applied 35 ms nominal UDP delay, uniform ±20 ms UDP jitter, and 8% probabilistic UDP drop. It did not change the TLS control path. Malformed traffic and the simulated interruption were separate trials.

## Measured transport and receiver results

| Sender and condition | Target Hz | Sent Hz | Applied Hz | Effective UDP loss | p95 arrival gap | p50 / p95 TLS RTT | p95 receiver processing | Receiver CPU¹ | Peak RSS |
| --- | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: | ---: |
| Dart, clean Mock | 60 | 59.55 | 59.56 | 0% | 25.00 ms | 2 / 13 ms | 138 µs | 1.25% | 39.59 MiB |
| Dart, clean Mock | 120 | 89.83 | 89.83 | 0% | 17.30 ms | 2 / 19 ms | 138 µs | 2.07% | 39.56 MiB |
| Dart, idle Mock² | 10 | 10.01 | 10.01 | 0% | 107.90 ms | 2 / 10 ms | 138 µs | 1.04% | 39.70 MiB |
| Python, clean Mock | 60 | 59.37 | 59.37 | 0% | 25.03 ms | 0.70 / 1.21 ms | 123 µs | 1.73% | 39.76 MiB |
| Python, clean Mock | 120 | 93.46 | 93.46 | 0% | 17.26 ms | 0.73 / 1.02 ms | 117 µs | 1.93% | 39.61 MiB |
| Python, degraded Mock | 60 | 59.84 | 45.65 | 23.33% | 49.55 ms | 0.74 / 1.24 ms | 163 µs | 0.38% | 39.38 MiB |
| Python, malformed traffic, Mock | 60 | 59.60 | 59.60 | 0%³ | 25.43 ms | 0.71 / 1.30 ms | 124 µs | 3.08% | 39.51 MiB |
| Python, interrupted Mock | 60 | 59.23 | 48.30⁴ | 0%³ | 25.82 ms | 0.71 / 1.03 ms | 128 µs | 2.04% | 39.73 MiB |
| Python, real vJoy | 60 | 59.85 | 59.85 | 0% | 24.91 ms | 0.77 / 2.10 ms | 425 µs | 3.39% | 45.22 MiB |

1. Process CPU time divided by elapsed time, expressed as a share of one logical core. The receiver process includes diagnostics and driver calls where applicable. RSS is Windows process working set. The Python and Dart senders are excluded. Native vJoy working set was 43.88 MiB at the start and 44.39 MiB at the end. These short runs cannot establish long-term memory growth.
2. The Dart client was configured for 60 Hz and explicitly put in its idle state. Idle transmitted 80 frames versus 476 in the active Dart run, about 83% fewer UDP writes over the same duration. That measures traffic and wakeup opportunities, not battery energy.
3. Loss is valid source frames offered to the simulated link minus accepted frames, divided by offered frames. Scheduler slots that never generated a packet, extra invalid traffic, and deliberate silence during the outage are outside that denominator.
4. The outage receiver rate includes the gap between sessions. Sender rate and the arrival-gap percentiles exclude the planned silence.

`Applied Hz` counts valid updates delivered to the receiver’s backend. vJoy can suppress identical reports while retaining its last output. Receiver processing measures the UDP callback through backend application, including driver submission in the native run. It excludes device input, Wi-Fi transit, OS joystick consumption, and ETS2. The packet-age estimate uses the protocol’s clock offset and millisecond timestamps. Its p95 was 1 ms in the clean Dart 60 Hz trial and 59 ms with injected UDP latency. TLS RTT is a separate measurement and includes client scheduling.

### Reliability observations

- **Delay, jitter, and loss.** Of 480 offered frames, 39 were deliberately dropped and 73 of the forwarded frames arrived too late in sequence to apply. The receiver accepted 368 frames. Interarrival p99 rose from 31.46 ms in the clean Python 60 Hz run to 58.36 ms under impairment. Last-value output remained driven by valid, in-order packets.
- **Malformed frames.** The receiver accepted all 478 valid frames alongside 595 extra datagrams. It rejected 357 malformed or unauthenticated datagrams, 119 stale timestamps, and 119 replays or out-of-order frames. The legitimate input watchdog kept running.
- **Interrupted UDP.** With TCP heartbeats still active, the receiver reset input 1,519 ms after the last send. The synthetic client paired again 1,831 ms after that send, including its deliberate 300 ms retry pause. The controller returned to neutral. The separate Dart integration test covers the production client’s reconnect logic after a control-socket interruption.
- **60 and 120 Hz.** The clean Dart trial ran near 60 Hz with zero network loss. Windows loopback tests did not sustain 120 Hz. Before the changes the Dart runs recorded 61.37 Hz at a configured 60 and 84.78 Hz at 120. After the changes they recorded 59.55 and 89.83 Hz. At 60 Hz p95 arrival gap stayed around 25 ms. OS and runtime scheduling were a larger contributor than the receiver’s sub-millisecond processing in these runs. Short single runs are insufficient to attribute all changes to the scheduler.

## Mobile rendering, sensors, and battery

The Android probe used the `Medium_Phone` x86-64 emulator, Android 17 API 37 (37.1 system image), four virtual CPUs, 2,048 MiB configured RAM, and a 1080 × 2400 display. It ran the debuggable APK with tracing enabled and headless SwiftShader software rendering. The cockpit was offline and used the factory touch wheel.

| Android emulator workload | Measured result |
| --- | --- |
| Alternating left/right ADB drags, two active frame windows | 9.70 and 11.00 rendered frames/s, 106 frames total |
| Frame-stage p95 across those two windows | Build 92.2–107.2 ms, raster 164.4–200.8 ms, total span 353.6–381.6 ms |
| Frames exceeding the 60 Hz budget in either stage | 106 of 106 |
| App CPU while steering | 45.0–71.4% of one virtual CPU over six one-second `top` samples |
| App memory after the touch run | 245.8 MiB PSS and 349.8 MiB RSS from `dumpsys meminfo` |

The emulator fell short of the frame target. Raster took longer than build in both sampled windows. Debug overhead and headless software rendering confound comparisons with a handset GPU. Launch and idle frame windows were excluded from the touch row.

The production Android adapter requests accelerometer and gyroscope samples every 10 ms and updates the motion filter output on a 10 ms timer. The motion display publishes changed values at roughly 30 Hz to avoid unnecessary UI work. The app stops sensor subscriptions outside motion steering and calibration, including when backgrounded. Touch steering does not need those sensor subscriptions.

With the emulator’s virtual motion sensors enabled, both streams carried timestamps spaced at 100 Hz across all three five-second windows. Arrival at Dart was burstier. The accelerometer delivered 97.5–101.8 Hz with p95 gaps of 23.3–58.1 ms. The gyroscope delivered 91.7–110.5 Hz with p95 gaps of 24.9–67.6 ms. Rates above 100 Hz in a delivery window reflect queued events arriving together. No additional sensor window was logged during the seven seconds after leaving motion steering. This verifies the observed emulator behavior without estimating handset sensor jitter or power draw.

The custom-cockpit widget test holds steering, accelerator, and brake simultaneously and checks each output before the next frame. It also checks pointer cancellation and release. The standard cockpit test verifies that an untouched clutch widget retains its identity during changes to the other controls. These are event delivery and rebuild-scope checks. They do not measure touchscreen scan rate, finger-to-photon delay, or physical Android FPS.

The audit moved touch rebuilds to individual steering, pedal, and button widgets, separated analog repaint regions, and reused constant button state. Receiver changes avoid rewriting identical vJoy states and repainting unchanged Windows diagnostics. Receiver packet history, log queues, diagnostic samples, and pending gear commands are bounded. Telemetry remains on a separate socket.

Motion steering also has a default 75 ms smoothing time constant and a limit of four normalized units per second. Those settings affect how quickly a tilt reaches game output even when the network and sensor delivery are fast. Phone touch scans, calibration, smoothing, wireless transit, vJoy and the game update loop all contribute to the latency a player feels.

No physical Android phone was attached to ADB during this audit. Local Wi-Fi latency, sustained physical display FPS, thermal throttling, battery drain, and input-to-game latency still need device testing. The measured idle packet reduction is not an estimate of percentage battery savings. A physical-device profile build is the appropriate way to assess frame budgets. [Flutter performance profiling](https://docs.flutter.dev/perf/ui-performance).

## Regression checks

Flutter analysis found no issues. All 31 Flutter tests and 35 receiver tests passed. Tests cover late ticker wakeups, idle cadence, independent pointers, unchanged sibling widgets, malformed and unauthenticated packets, session recovery, motion filtering, and preservation of vJoy safe positions when unchanged live writes are skipped.

## Reproduce measurements

From `pc_receiver`, with the Flutter package dependencies already installed, run PowerShell commands such as:

```powershell
uv sync --locked --extra desktop
$dart = 'C:\path\to\flutter\bin\cache\dart-sdk\bin\dart.exe'
uv run --locked python -m drivelink_receiver.benchmark --duration 8 --seed 6401 `
  --dart $dart --output "$env:TEMP\drivelink-performance.json"
```

The default simulator runs clean, degraded, malformed, and outage trials. Supplying `--dart` adds the production Dart sender at both rates and a 10 Hz idle comparison. Use `--rates`, `--scenarios`, and `--duration` to narrow the run. To measure driver submission, close games, use a free vJoy device, and add `--vjoy-profile` with the path to a valid receiver profile. The benchmark sends synthetic controls to that device and releases it at the end.

From `mobile_app`, use a connected physical Android device to run:

```powershell
flutter run --profile --dart-define=DRIVELINK_PERF_TRACE=true -d <android-device-id>
adb -s <android-device-id> logcat -s flutter:I
adb -s <android-device-id> shell dumpsys meminfo io.drivelink.drivelink
adb -s <android-device-id> shell dumpsys batterystats --charged io.drivelink.drivelink
```

Capture `DriveLinkPerf` frame and sensor lines while steering continuously, while using motion steering, and after leaving the cockpit. The frame log reports build, raster, and total-span p95 plus frames whose build or raster stage exceeded the 16.67 ms budget. `rendered_hz` counts frames actually produced during the window, so a static screen naturally reports fewer. Compare battery measurements over matched run lengths, screen brightness, radio conditions, and thermal state. [Android `dumpsys` reference](https://developer.android.com/tools/dumpsys).
