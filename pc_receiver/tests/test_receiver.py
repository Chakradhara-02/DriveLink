import asyncio
import contextlib
import json
import os
import shutil
import socket
import subprocess
import sys
import unittest
from pathlib import Path
from threading import Event
from time import monotonic
from unittest.mock import patch

from drivelink_receiver import cli, wire
from drivelink_receiver.configuration import LOOPBACK, ListenerConfig
from drivelink_receiver.controller_state import NEUTRAL, ControllerState
from drivelink_receiver.demo_client import pinned_connect
from drivelink_receiver.network import Receiver
from drivelink_receiver.telemetry import LAYOUT, TelemetryAdapter
from drivelink_receiver.virtual_joystick import MockJoystick

ROOT = Path(__file__).resolve().parents[2]
FIXTURES = json.loads(
    (ROOT / "protocol/fixtures/receiver-v2.json").read_text(
        encoding="utf-8"
    )
)
STATE = ControllerState(-.5, .75, .25, .5, frozenset({"horn", "headlights"}))
DART = os.environ.get("DRIVELINK_DART") or shutil.which("dart.exe" if os.name == "nt" else "dart")


class ReceiverUnits(unittest.TestCase):
    def test_cli_rejects_invalid_port(self):
        result = subprocess.run(
            [sys.executable, "-m", "drivelink_receiver", "--tcp-port", "65536"],
            capture_output=True, text=True, timeout=10,
        )
        self.assertEqual(result.returncode, 2)
        self.assertIn("port must be between 0 and 65535", result.stderr)

    def test_cli_reports_bind_error(self):
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as blocker:
            blocker.bind((LOOPBACK, 0))
            blocker.listen()
            with contextlib.redirect_stdout(None):
                with self.assertLogs("drivelink_receiver.cli", level="ERROR") as logs:
                    result = cli.main(["--tcp-port", str(blocker.getsockname()[1])])
        self.assertEqual(result, 1)
        self.assertIn("Could not start the receiver", logs.output[0])

    def test_interrupt_exits_successfully(self):
        with patch("drivelink_receiver.cli.Receiver.run", side_effect=KeyboardInterrupt):
            with contextlib.redirect_stdout(None):
                with self.assertLogs("drivelink_receiver.cli", level="INFO") as logs:
                    self.assertEqual(cli.main([]), 0)
        self.assertIn("Receiver stopped", logs.output[0])

    def test_parser_validates_input_ranges_and_types(self):
        session, key = bytes.fromhex(FIXTURES["session"]), bytes.fromhex(FIXTURES["key"])
        valid = bytes.fromhex(FIXTURES["packet_hex"])
        self.assertEqual(wire.input_frame(valid, session, key).controller, STATE)
        self.assertEqual(wire.encode_input(session, key, 12, 1234567, STATE), valid)
        invalid_axis = wire.encode_input(session, key, 12, 1234567, ControllerState(brake=float("nan")))
        for message in (bytes.fromhex(FIXTURES["bad_mac_hex"]), invalid_axis, valid[:-1]):
            with self.assertRaises(ValueError):
                wire.input_frame(message, session, key)
        for data in (b"[]", b"\xff", b"{" * 1025, b"invalid"):
            with self.subTest(data=data[:10]), self.assertRaises(ValueError):
                wire.decode(data)

    def test_mock_resets_axes_and_buttons(self):
        driver = MockJoystick()
        with self.assertRaises(RuntimeError):
            driver.apply(NEUTRAL)
        driver.start()
        driver.apply(ControllerState(brake=0.7, buttons=frozenset({"horn"})))
        self.assertEqual(driver.state.brake, 0.7)
        self.assertIn("horn", driver.state.buttons)
        driver.close()
        self.assertEqual(driver.state, NEUTRAL)
        self.assertIn("inactive", driver.status)

    def test_bind_defaults_to_loopback_and_validates_ports(self):
        self.assertEqual(ListenerConfig().host, LOOPBACK)
        self.assertEqual(ListenerConfig(allow_lan=True, lan_address="192.168.1.42").host, "192.168.1.42")
        with self.assertRaises(ValueError):
            ListenerConfig(allow_lan=True, lan_address="8.8.8.8")
        with self.assertRaises(ValueError):
            ListenerConfig(udp_port=-1)


class RecordingJoystick(MockJoystick):
    def __init__(self):
        super().__init__()
        self.horn_edges = []
        self.camera_pulsed = False
        self.camera_panned = False

    def apply(self, state):
        before = "horn" in self.state.buttons
        super().apply(state)
        after = "horn" in state.buttons
        self.camera_pulsed |= {"camera", "range_drive"} <= state.buttons
        self.camera_panned |= {"camera_right", "range_drive"} <= state.buttons
        if before != after:
            self.horn_edges.append(after)


class NetworkTests(unittest.IsolatedAsyncioTestCase):
    async def asyncSetUp(self):
        self.driver = RecordingJoystick()
        self.telemetry_reading = None
        self.receiver = Receiver(ListenerConfig(0, 0, input_timeout=0.65, discovery_port=0),
                                 joystick=self.driver,
                                 telemetry=TelemetryAdapter(lambda: self.telemetry_reading))
        self.stop = Event()
        self.task = asyncio.create_task(self.receiver.run(self.stop))
        self.addAsyncCleanup(self._stop_receiver)
        self.ports = await self._snapshot(lambda snapshot: snapshot.udp_port is not None)

    async def _stop_receiver(self):
        self.stop.set()
        await asyncio.wait_for(self.task, timeout=3)

    async def _snapshot(self, condition):
        async with asyncio.timeout(3):
            while not condition(snapshot := self.receiver.snapshots.read()):
                await asyncio.sleep(0.02)
        return snapshot

    async def _connect(self, code=None):
        reader, writer = await pinned_connect(LOOPBACK, self.ports.tcp_port, self.receiver.identity.fingerprint)
        self.addAsyncCleanup(self._close, writer)
        writer.write(wire.encode({
            "type": "hello", "version": 2, "name": "DriveLink Test Phone",
            "code": self.receiver.pairing_code if code is None else code,
        }))
        await writer.drain()
        return reader, writer, wire.decode(await asyncio.wait_for(reader.readline(), 2))

    async def test_telemetry_requires_session_token_and_closes_with_control(self):
        async def subscribe(token):
            reader, writer = await pinned_connect(LOOPBACK, self.ports.tcp_port,
                                                  self.receiver.identity.fingerprint)
            self.addAsyncCleanup(self._close, writer)
            writer.write(wire.encode({"type": "telemetry_subscribe", "version": 1, "token": token}))
            await writer.drain()
            return reader

        _, control, welcome = await self._connect()
        rejected = await subscribe(welcome["key"])
        self.assertEqual(await asyncio.wait_for(rejected.readline(), 2), b"")
        telemetry = await subscribe(welcome["telemetry_token"])
        frame = wire.decode(await asyncio.wait_for(telemetry.readline(), 2))
        self.assertEqual(frame, {"type": "telemetry", "version": 1, "status": "unavailable", "values": {}})
        await self._close(control)
        await asyncio.wait_for(telemetry.read(), 2)
        self.assertIsNone(self.receiver.snapshots.read().device)

    async def test_layout_acknowledgement_discards_pre_mapping_input(self):
        reader, writer, welcome = await self._connect()
        self.assertEqual(welcome["layout_version"], 1)
        ping = wire.decode(await asyncio.wait_for(reader.readline(), 2))
        writer.write(wire.encode({"type": "pong", "id": ping["id"]}))
        await writer.drain()
        self._send(welcome)
        await self._snapshot(lambda s: s.controller == STATE)
        layout = json.loads((ROOT / "protocol/fixtures/layout-v1.json").read_text(encoding="utf-8"))
        writer.write(wire.encode(layout))
        await writer.drain()
        ack = wire.decode(await asyncio.wait_for(reader.readline(), 2))
        self.assertEqual(ack, {"type": "layout_ack", "id": 1, "accepted": True, "reason": None})
        self._send(welcome, 19)
        await self._snapshot(lambda s: s.controller == NEUTRAL)
        await asyncio.sleep(.07)
        self.assertEqual(self.driver.state, NEUTRAL)
        self._send(welcome, 21)
        await self._snapshot(lambda s: s.controller == STATE)

    async def test_automatic_tcp_controls_survive_short_presses_and_reset(self):
        reader, writer, welcome = await self._connect()
        self.assertEqual(welcome["automatic_version"], 1)

        async def message(kind):
            async with asyncio.timeout(2):
                while packet := await reader.readline():
                    reply = wire.decode(packet)
                    if reply["type"] == "ping":
                        writer.write(wire.encode({"type": "pong", "id": reply["id"]}))
                    if reply["type"] == kind:
                        return reply
            self.fail(f"Missing {kind}")

        layout = json.loads((ROOT / "protocol/fixtures/automatic-v1.json").read_text(encoding="utf-8"))
        pan = json.loads((ROOT / "protocol/fixtures/automatic-pan-v1.json").read_text(encoding="utf-8"))
        layout["buttons"].update(pan["buttons"])
        writer.write(wire.encode({"type": "layout", "version": 1, "id": 1,
                                  "after_sequence": -1, "mapping": layout}))
        self.assertTrue((await message("layout_ack"))["accepted"])
        self._send(welcome)
        await self._snapshot(lambda snap: snap.controller.accelerator == STATE.accelerator)
        self.assertEqual(self.driver.state.clutch, 0)
        self.assertEqual(self.driver.state.buttons, set())
        for ident, action, target in [(1, "press", "horn"), (2, "release", "horn"),
                                      (3, "select", "range_drive"), (4, "pulse", "high_beams")]:
            writer.write(wire.encode({"type": "automatic", "version": 1, "id": ident,
                                      "action": action, "target": target}))
        for _ in range(4):
            self.assertTrue((await message("automatic_ack"))["accepted"])
        self.assertEqual(self.driver.horn_edges[0], True)
        self.assertEqual(self.driver.state.buttons, {"range_drive", "horn", "high_beams"})
        self._send(welcome, 13)
        await self._snapshot(lambda snap: snap.controller.buttons == {"range_drive"})
        for command in pan["commands"]:
            writer.write(wire.encode(command))
            self.assertTrue((await message("automatic_ack"))["accepted"])
            expected = {"range_drive"}
            if command["target"] != "center":
                expected.add(command["target"])
            self.assertEqual(self.driver.state.buttons, expected)
            self.assertEqual(self.driver.state.brake, STATE.brake)
        writer.write(wire.encode({"type": "automatic", "version": 1, "id": 8,
                                  "action": "pan", "target": "camera_left"}))
        self.assertTrue((await message("automatic_ack"))["accepted"])
        writer.write(wire.encode({"type": "automatic", "version": 1, "id": 9,
                                  "action": "reset", "after_sequence": 20}))
        self.assertTrue((await message("automatic_ack"))["accepted"])
        self._send(welcome, 19)
        await asyncio.sleep(.08)
        self.assertEqual(self.driver.state, NEUTRAL)
        await self._close(writer)
        await self._snapshot(lambda snap: snap.device is None)

    @staticmethod
    async def _close(writer):
        writer.close()
        with contextlib.suppress(OSError):
            await writer.wait_closed()

    def _send(self, welcome, seq=12, *, age=0, key=None, state=STATE):
        packet = wire.encode_input(
            bytes.fromhex(welcome["session"]), key or bytes.fromhex(welcome["key"]),
            seq, int(monotonic() * 1000) - age, state,
        )
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as udp:
            udp.sendto(packet, (LOOPBACK, self.ports.udp_port))

    async def test_live_input_latency_packet_rate_and_control_disconnect(self):
        reader, writer, welcome = await self._connect()
        self.assertEqual(welcome["type"], "welcome")
        ping = wire.decode(await asyncio.wait_for(reader.readline(), 2))
        self.assertEqual(ping["type"], "ping")
        writer.write(wire.encode({"type": "pong", "id": ping["id"]}))
        await writer.drain()
        self._send(welcome)
        snapshot = await self._snapshot(
            lambda s: s.packet_rate == 1 and s.device is not None and s.device.latency_ms is not None
        )
        self.assertEqual(snapshot.device.name, "DriveLink Test Phone")
        self.assertEqual(snapshot.controller, STATE)
        self.assertEqual(self.driver.state, snapshot.controller)
        await self._close(writer)
        snapshot = await self._snapshot(lambda s: s.device is None)
        self.assertEqual(snapshot.controller, NEUTRAL)
        self.assertEqual(snapshot.packet_rate, 0)
        self.assertEqual(self.driver.state, NEUTRAL)

    async def test_wrong_token_bad_frame_and_replay_do_not_refresh_watchdog(self):
        reader, _, welcome = await self._connect()
        self._send(welcome)
        await self._snapshot(lambda s: s.packet_rate == 1)
        self._send(welcome, 13, key=b"x" * 32)
        self._send(welcome, 12)
        self._send(welcome, 11)
        self._send(welcome, 14, age=1000)
        self._send(welcome, 15, age=-1000)
        self._send(welcome, 16, state=ControllerState(steering=1.25))
        await asyncio.sleep(0.1)
        self.assertEqual(self.receiver.snapshots.read().packet_rate, 1)
        snapshot = await self._snapshot(lambda s: s.device is None)
        self.assertEqual(snapshot.controller, NEUTRAL)
        self.assertEqual(self.driver.state, NEUTRAL)
        await asyncio.wait_for(reader.read(), 2)
        self.assertTrue(reader.at_eof())

    async def test_rejects_incorrect_pairing_code_and_second_client(self):
        code = "8" * 8 if self.receiver.pairing_code != "8" * 8 else "9" * 8
        _, _, rejected = await self._connect(code)
        self.assertEqual(rejected["reason"], "invalid pairing code")
        await asyncio.sleep(.35)
        _, _, welcome = await self._connect()
        self.assertEqual(welcome["type"], "welcome")
        _, _, busy = await self._connect()
        self.assertEqual(busy["reason"], "receiver busy")

    async def test_stop_releases_ports_and_neutralizes_output(self):
        _, _, welcome = await self._connect()
        self._send(welcome)
        await self._snapshot(lambda s: s.packet_rate == 1)
        await self._stop_receiver()
        self.assertEqual(self.driver.state, NEUTRAL)
        self.assertIsNone(self.receiver.snapshots.read().tcp_port)
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as udp:
            udp.bind((LOOPBACK, self.ports.udp_port))

    async def test_heartbeat_loss_resets_even_with_fresh_udp(self):
        reader, _, welcome = await self._connect()
        self.assertEqual(welcome["type"], "welcome")
        for sequence in range(35):
            self._send(welcome, sequence)
            await asyncio.sleep(.09)
        snapshot = self.receiver.snapshots.read()
        self.assertIsNone(snapshot.device)
        self.assertEqual(self.driver.state, NEUTRAL)
        await asyncio.wait_for(reader.read(), 2)
        self.assertTrue(reader.at_eof())

    async def test_partial_startup_releases_tcp_when_udp_port_is_in_use(self):
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as tcp:
            tcp.bind((LOOPBACK, 0))
            port = tcp.getsockname()[1]
        with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as udp:
            udp.bind((LOOPBACK, 0))
            candidate = Receiver(ListenerConfig(port, udp.getsockname()[1]))
            with self.assertRaises(OSError):
                await candidate.run()
        with socket.socket(socket.AF_INET, socket.SOCK_STREAM) as verify:
            verify.bind((LOOPBACK, port))

    @unittest.skipUnless(DART, "set DRIVELINK_DART to the Flutter SDK's Dart executable")
    async def test_dart_discovers_pairs_transmits_commands_and_reconnects(self):
        fixture = json.loads((ROOT / "protocol/fixtures/telemetry-v1.json").read_text())
        self.telemetry_reading = (LAYOUT.pack(2, 1, 2, 0, 1000, *fixture["bridge_values"]), 1001)
        process = await asyncio.create_subprocess_exec(
            DART, "tool/receiver_integration.dart",
            str(self.ports.tcp_port), str(self.receiver.discovery_port),
            cwd=ROOT / "mobile_app", stdin=asyncio.subprocess.PIPE,
            stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE,
        )
        try:
            process.stdin.write(self.receiver.identity.ticket.encode() + b"\n")
            await process.stdin.drain()
            process.stdin.close()
            async with asyncio.timeout(25):
                first = (await process.stdout.readline()).strip()
                if not first:
                    self.fail((await process.stderr.read()).decode(errors="replace"))
                self.assertEqual(first, b"discovered")
                self.assertEqual((await process.stdout.readline()).strip(), b"rejected-unpinned")
                self.assertEqual((await process.stdout.readline()).strip(), b"connected")
                snapshot = await self._snapshot(lambda s: s.packet_rate > 5
                                                and s.controller.steering == -.5
                                                and self.driver.last_gear == "gear_up")
                self.assertEqual(snapshot.controller.steering, -.5)
                self.assertEqual(snapshot.controller.accelerator, .75)
                self.assertEqual(snapshot.controller.brake, .25)
                self.assertEqual(snapshot.controller.clutch, .5)
                self.assertIn("headlights", snapshot.controller.buttons)
                self.assertEqual(self.driver.horn_edges, [True, False])
                self.assertIsNotNone(snapshot.device.latency_ms)
                await asyncio.sleep(1.1)
                rate = self.receiver.snapshots.read().packet_rate
                self.assertGreaterEqual(rate, 30)
                self.assertLessEqual(rate, 55)
                self.receiver._session.writer.close()
                await self._snapshot(lambda s: s.device is None and self.driver.state == NEUTRAL)
                self.assertEqual((await process.stdout.readline()).strip(), b"reconnected")
                self.assertEqual((await process.stdout.readline()).strip(), b"automatic")
                _, error = await process.communicate()
                self.assertEqual(process.returncode, 0, error.decode(errors="replace"))
                self.assertTrue(self.driver.camera_pulsed)
                self.assertTrue(self.driver.camera_panned)
        finally:
            if process.returncode is None:
                process.kill()
                await process.communicate()
