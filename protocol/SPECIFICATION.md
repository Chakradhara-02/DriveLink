# DriveLink wire protocol v2

Version 2 connects the Flutter app, Windows receiver, and Python demo sender. The receiver accepts one controller session. Integer fields are unsigned unless specified. Local development can use IPv4 loopback. LAN mode binds the control and input sockets to a selected RFC 1918 interface and accepts only private IPv4 peers. Use a trusted private network. Keep router port forwarding and public firewall exposure disabled.

| Transport | Default port | Purpose |
| --- | --- | --- |
| TCP with TLS | 48100 | Pairing, configuration, round-trip probes, gear commands |
| UDP | 48101 | Authenticated controller snapshots |
| UDP | 48102 | Local discovery |

## Discovery and manual addressing

The client broadcasts the exact ASCII string `DLNK_DISCOVER_V2` to IPv4 UDP port 48102. The receiver unicasts a JSON object with `type: "receiver"`, `version: 2`, a display `name`, the receiver IPv4 `host`, and its configured `tcp_port`. Discovery is unauthenticated. The app requires the advertised host to match the source IPv4 address and authenticates it during pairing. Users can enter the PC IPv4 address and TCP port directly when the network blocks broadcast.

## Secure pairing and the control channel

On every receiver start, an ephemeral self-signed certificate and an eight-digit random pairing code are generated. The desktop app copies a pairing ticket in the format `<lowercase hex SHA-256 fingerprint of certificate DER>:<eight-digit code>`. Transfer it directly from the PC to the phone. The client requires the exact certificate fingerprint before sending the code. The server verifies the code inside TLS and briefly throttles subsequent attempts after rejection. The ticket is reusable for automatic reconnection until the receiver restarts.

Control messages are UTF-8 JSON objects terminated by LF, up to 1,024 bytes including LF. The server requires TLS 1.3.

| Direction | Type | Fields and handling |
| --- | --- | --- |
| Client → server | `hello` | `version: 2`, printable `name`, string `code`, optional `rate_hz` from 10 to 120. Default 60. Send within two seconds of the TLS connection. |
| Server → client | `welcome` | `version: 2`, hex `session` (16 random bytes), hex `key` (32 random bytes), `udp_port`, `server_ms` (server monotonic milliseconds), `rate_hz`. |
| Server → client | `error` | `reason` for rejected pairing or a busy receiver. |
| Server → client | `ping` | Integer `id`. Sent about every 600 ms. |
| Client → server | `pong` | Echo the matching ping `id`. The server measures RTT. |
| Client → server | `probe` | Integer `id`. |
| Server → client | `probe_ack` | Echo `id` and include `server_ms`. The client measures RTT and can refresh its clock offset. |
| Client → server | `configure` | Integer `rate_hz` in 10–120. The client uses the confirmed rate. This is a target, subject to device scheduling. |
| Server → client | `configured` | Confirmed `rate_hz`. |
| Client → server | `gear` | Increasing integer `id`, `action` of `gear_up` or `gear_down`. |
| Server → client | `gear_ack` | Matching `id` and boolean `accepted`. A fresh controller stream must be present. Commands are scoped to the active session and are not replayed after reconnect. |

On reconnect, a fresh key and session ID are issued and packet and command counters restart. The app retries transient failures with a bounded backoff and stops retrying on certificate or pairing-code rejection. TLS credentials, session keys, and raw authentication tags are never advertised in discovery.

## UDP controller snapshots

Each snapshot is exactly **90 bytes**. All numeric fields use network byte order. Axes use IEEE 754 binary32.

| Offset | Size | Field |
| --- | --- | --- |
| 0 | 4 | ASCII `DLNK` |
| 4 | 1 | Version `2` |
| 5 | 1 | Reserved, must be zero |
| 6 | 16 | Session identifier |
| 22 | 8 | Sequence number from 0 to 2⁶³ − 1, strictly increasing |
| 30 | 8 | Timestamp from 0 to 2⁶³ − 1 in estimated server monotonic milliseconds |
| 38 | 4 | Steering, −1 through +1 |
| 42 | 4 | Accelerator, 0 through 1 |
| 46 | 4 | Brake, 0 through 1 |
| 50 | 4 | Clutch, 0 through 1 |
| 54 | 4 | Button bitmask |
| 58 | 32 | HMAC-SHA-256 of bytes 0–57 with the session key |

Button bits 0–6 represent horn, left indicator, right indicator, headlights, parking brake, cruise control, and camera, respectively. Clear bits represent released buttons. All higher bits must be zero. The app sends extra snapshots for button transitions and safety resets so short presses can be observed between regular samples. Gear commands travel over the reliable channel. The UDP payload is authenticated but visible on the local network.

The client estimates the server clock using the midpoint of hello/welcome or probe/ack exchanges and sends nondecreasing timestamps. The receiver requires a correct size, magic, version, flags, source IPv4, session identifier, HMAC, ranges, and reserved bits. It discards timestamps older than 500 ms or more than 250 ms ahead, regressions, and non-increasing sequences. Rejected packets neither affect controls nor extend the watchdog.

## Liveness and compatibility

Start streaming within three seconds after pairing. The receiver resets the selected controller backend and drops the session after 1.5 seconds without valid input, 2.5 seconds without a valid heartbeat, loss of TCP, or receiver shutdown. On interruption the mobile app clears latched and analog inputs and reconnects with a fresh session.

The negotiated rate is the mobile app’s active driving rate. The app can send 10 Hz neutral frames while no cockpit is active or the app is in the background, subject to Android scheduling. Immediate release and safety-reset frames can briefly exceed the periodic rate.

The previous plaintext v1 wire format is unsupported. [Shared binary fixtures](fixtures/receiver-v2.json) cover the valid packet and a modified HMAC. The Python integration suite launches the Dart client used by Flutter to verify discovery, certificate rejection, live inputs, reliable gear, rate changes, timeout reset, and reconnection over real sockets.

## QR offers and trusted connections

A LAN receiver can display a `drivelink://pair/v1` QR URI with exactly four query fields `host`, `port`, `pin`, and `token`. The host is a private IPv4 address and the port is the TCP control port. The pin is the 64-character SHA-256 certificate fingerprint. The token is a 64-character lowercase hexadecimal value generated by the receiver. Issuing a new QR invalidates the old offer. Offers are single-use, expire after 120 seconds by the receiver’s monotonic clock, and are held in memory. [Shared QR fixture](fixtures/pairing-v1.json).

After pinning TLS, `hello` supplies exactly one of `code` (manual pairing), `pairing_token` (QR offer), or `resume` (trusted PC). `remember: true` requests a `resume` credential in a successful `welcome` for either manual or QR pairing. That opaque credential is authenticated by the receiver’s persistent trust key and is valid for 90 days from issuance. The desktop and CLI share the receiver’s per-user identity and trust key across restarts. Resume establishes a fresh session identifier and input key. Legacy `hello` with only `code` remains accepted.

Discovery can advertise a `pin` to help find a saved PC after an address change. The discovery message is unauthenticated and does not convey authority. The mobile client verifies the TLS certificate before sending any credential. The QR offer, trusted credential, and pairing code are absent from discovery packets and input datagrams. The receiver drops control output on TCP loss and does not restore held inputs after a resumed session.

## ETS2 telemetry extension

The receiver may include `telemetry_version: 1` and a 64-hex-digit `telemetry_token` in the existing version 2 `welcome`. A dashboard client opens a **second TLS connection** to the control port, pins the same certificate, and sends a newline-terminated `{"type":"telemetry_subscribe","version":1,"token":"<telemetry_token>"}`. The receiver accepts at most one telemetry stream from the paired session's IPv4 address. The token is unique to the control session and expires with it. The input HMAC key cannot authorize telemetry. Older clients can ignore the optional welcome fields.

The receiver sends newline-delimited `{"type":"telemetry","version":1,"status":"live","values":{...}}` approximately ten times per second. Messages retain the 1024-byte line limit. Source states are `live`, `paused`, `closed`, `unavailable`, and `stale`. Absent fields are omitted. `values` is empty outside `live`. Disconnect and timeout are local client states. The client may close the telemetry socket independently of controller pairing. Stalled telemetry writes time out without blocking control or input processing.

Fields include `speed_mps` (signed), `rpm`, `gear` (signed, zero for neutral), `fuel_l`, `fuel_capacity_l`, `coolant_c`, `engine_on`, `parking_brake`, `left_indicator`, `right_indicator`, `low_beam`, `high_beam`, `cruise_on`, `cruise_mps`, `truck_wear`, `trailer_wear` (ratios), `distance_m`, `eta_s`, and `speed_limit_mps`. The [simulated fixture](fixtures/telemetry-v1.json) shows their wire types.

Windows bridge layout 2 introduced optional `steering_effective` and `steering_input` fields in `[-1, 1]` with counterclockwise positive, and `displayed_gear` as a signed integer. Missing or out-of-range values are omitted. The telemetry socket format remains version 1. [Steering and gear sample](fixtures/telemetry-steering-v1.json).

Windows bridge layout 3 adds optional `effective_brake` in `[0, 1]`, `vertical_accel_mps2`, and `transmission_mode` (`arcade`, `automatic`, `manual`, or `hshifter`). The receiver also includes `body_wear` as the maximum reported cabin and chassis wear and `sample_ms` as the source's monotonic sample stamp. The receiver prefers layout 3 and falls back to 2 or 1. These fields extend telemetry version 1 without changing UDP controller frames. [Haptic telemetry sample](fixtures/telemetry-events-v1.json).

## Session layout assignments

A receiver can advertise `layout_version: 1` in its version 2 `welcome`. The paired client may then send `layout` JSON on the reliable control socket. Include `version: 1`, a nonnegative strictly increasing `id`, `after_sequence` (last UDP sequence before the change, or `-1` before the first packet), and `mapping`. A mapping supplies every named controller axis and button. Axis values are exact vJoy axis names or `null` for off. Each button is `0` for off or a unique number from 1 to 128. Send `mapping: null` to restore the receiver profile. See the [shared layout command fixture](fixtures/layout-v1.json).

The receiver validates the mapping against the acquired device, clears old state and pending gear commands, and discards UDP packets through the cutoff. It replies with `layout_ack`, the request `id`, `accepted`, and `reason` (null on success). The client sends neutral UDP snapshots while waiting and keeps inputs neutral on rejection. Assignments apply only to this controller session and cannot change the PC's device ID, polarity, or safe values. The binary controller packet is unchanged.

## Automatic cockpit extension

`automatic_version: 1` in `welcome` enables automatic mode. A `layout` request sets `mapping.automatic` to `true`, supplies steering/accelerator/brake axes and a null clutch axis, and supplies every distinct automatic button from the [shared mapping fixture](fixtures/automatic-v1.json). Once acknowledged, UDP supplies just the three analog values. The receiver ignores legacy UDP buttons and clutch for that session. The basic packet layout and older clients are unchanged.

Send `{"type":"automatic","version":1,"id":1,"action":"select","target":"range_drive"}` on the paired control connection. Request IDs are strictly increasing within the session. `select` accepts `range_drive`, `range_neutral`, or `range_reverse` and holds exactly one button. `pulse` accepts the dashboard buttons other than horn. `press`, `release`, or `cancel` apply to `horn`. The receiver queues at most four pending activations per output, holds completed taps for at least 100 ms, and releases for at least 50 ms between repeated pulses. A cancelled horn releases immediately. The response is `automatic_ack` with the request `id` and an `accepted` boolean.

`reset` includes `after_sequence` instead of a target. It clears the analog state, held range, and all queued pulses. Previously sent UDP packets through that sequence cannot reapply input. Returning to the desktop layout or disconnecting clears all automatic outputs. The receiver still resets outputs if the session watchdog expires.

An updated receiver also accepts automatic mappings with both `camera_left` and `camera_right` assigned to unique buttons, typically 15 and 16. In this layout, `action: "pan"` accepts `camera_left`, `camera_right`, or `center` and holds at most one direction. `center`, reset, layout change, and disconnect release both directions. A mapping without the two extra buttons retains the original automatic behavior. [Camera pan mapping and commands](fixtures/automatic-pan-v1.json).
