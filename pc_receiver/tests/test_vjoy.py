import asyncio
import contextlib
import ctypes
import json
import os
import socket
import unittest
from dataclasses import replace
from pathlib import Path
from threading import Event
from time import monotonic
from unittest.mock import patch

from drivelink_receiver import vjoy, wire
from drivelink_receiver.configuration import LOOPBACK, ListenerConfig
from drivelink_receiver.controller_state import ControllerState, NEUTRAL
from drivelink_receiver.demo_client import pinned_connect
from drivelink_receiver.joystick_profile import AxisBinding, AxisRange, JoystickProfile
from drivelink_receiver.network import Receiver
from drivelink_receiver.virtual_joystick import BackendError
from drivelink_receiver.vjoy import Device, DeviceStatus, DriverProbe, PositionV3, VJoyBackend


class FakeVJoySdk:
    def __init__(self, *, buttons=128, axes=None):
        self.axes = axes if axes is not None else (
            ("X", AxisRange(-1000, 3000)), ("Y", AxisRange(10, 210)),
            ("Z", AxisRange(-8, 8)), ("Rz", AxisRange(0, 100)), ("Slider", AxisRange(1, 99)),
        )
        self.buttons = buttons
        self.device_status = DeviceStatus.FREE
        self.fail_acquire = False
        self.fail_write = False
        self.calls = []
        self.reports = []

    def status(self, device):
        return self.device_status

    def acquire(self, device):
        self.calls.append(("acquire", device))
        if self.fail_acquire:
            return False
        self.device_status = DeviceStatus.OWNED
        return True

    def release(self, device):
        self.calls.append(("release", device))
        self.device_status = DeviceStatus.FREE

    def describe(self, device):
        return Device(device, self.device_status, self.axes, self.buttons)

    def write(self, device, position):
        self.calls.append(("write", device))
        if self.fail_write:
            return False
        self.reports.append(PositionV3.from_buffer_copy(bytes(position)))
        return True


class VJoyTests(unittest.TestCase):
    def setUp(self):
        self.sdk = FakeVJoySdk()
        self.seconds = 0

    def backend(self, profile=None):
        return VJoyBackend(
            profile or JoystickProfile(),
            loader=lambda: (self.sdk, DriverProbe("Test SDK")),
            clock=lambda: self.seconds,
        )

    def test_position_abi_matches_the_windows_sdk(self):
        self.assertEqual(ctypes.sizeof(PositionV3), 124)
        self.assertEqual(PositionV3.wAxisX.offset, 16)
        self.assertEqual(PositionV3.wAccelerator.offset, 52)
        self.assertEqual(PositionV3.wSteering.offset, 64)
        self.assertEqual(PositionV3.lButtons.offset, 76)
        self.assertEqual(PositionV3.bHatsEx3.offset, 92)
        self.assertEqual(PositionV3.lButtonsEx3.offset, 104)
        self.assertEqual(PositionV3.wAxisVBRZ.offset, 120)

    def test_profile_validates_and_round_trips(self):
        profile = JoystickProfile.from_json(
            '{"device":2,"axes":{"steering":{"axis":"Dial","inverted":true,"safe":-0.25}},'
            '"buttons":{"horn":128}}'
        )
        self.assertEqual(JoystickProfile.from_json(profile.to_json()), profile)
        for value in (
            '{"device":0}', '{"axes":{"steering":{"axis":"Y"}}}',
            '{"axes":{"brake":{"axis":"Z","safe":-1}}}',
            '{"buttons":{"horn":1}}', '{"buttons":{"horn":129}}',
            '{"axes":{"unknown":null}}',
        ):
            with self.subTest(value=value), self.assertRaises(ValueError):
                JoystickProfile.from_json(value)

    def test_maps_simultaneous_axes_and_buttons_across_all_button_banks(self):
        profile = JoystickProfile(
            axes=(AxisBinding("X", True, .25), AxisBinding("Y", True),
                  AxisBinding("Z"), AxisBinding("Rz", safe=.1)),
            buttons=(1, 2, 32, 33, 65, 128, 0, 0, 0),
        )
        backend = self.backend(profile)
        backend.start()
        try:
            backend.apply(ControllerState(-.5, .75, .25, .8, frozenset({
                "horn", "left_indicator", "right_indicator", "headlights",
            })))
            self.assertEqual(backend.output.axes, (
                ("X", 2000), ("Y", 60), ("Z", -4), ("Rz", 80), ("Slider", 50),
            ))
            report = self.sdk.reports[-1]
            self.assertEqual(report.bDevice, 1)
            self.assertEqual((report.wAxisX, report.wAxisY, report.wAxisZ, report.wAxisZRot),
                             (2000, 60, -4, 80))
            self.assertEqual((report.lButtons, report.lButtonsEx1, report.lButtonsEx2, report.lButtonsEx3),
                             (1 << 31, 1, 1, 1 << 31))
            self.assertEqual(report.bHats, 0xFFFFFFFF)
            self.assertEqual(backend.output.buttons, (32, 33, 65, 128))
            backend.reset()
            self.assertEqual(dict(backend.output.axes), {"X": 500, "Y": 210, "Z": -8, "Rz": 10, "Slider": 50})
            self.assertEqual(backend.output.buttons, ())
        finally:
            backend.close()
        self.assertEqual(self.sdk.calls[-2:], [("write", 1), ("release", 1)])
        self.assertIsNone(backend.output)

    def test_mobile_mapping_retains_device_settings_and_restores_desktop_profile(self):
        initial = JoystickProfile(device=2, axes=(AxisBinding("X", True, .25),
                                                  AxisBinding("Y"), AxisBinding("Z"), AxisBinding("Rz")))
        backend = self.backend(initial)
        backend.start()
        self.addCleanup(backend.close)
        mapping = json.loads((Path(__file__).resolve().parents[2] /
                              "protocol/fixtures/layout-v1.json").read_text(encoding="utf-8"))["mapping"]
        backend.configure_layout(mapping)
        self.assertEqual(backend.profile.device, 2)
        self.assertEqual(backend.profile.axes[0], AxisBinding("Slider", True, .25))
        self.assertEqual(dict(backend.output.axes)["Slider"], 38)
        backend.apply(ControllerState(steering=.5, buttons=frozenset({"horn"})))
        self.assertEqual(backend.output.buttons, (15,))
        invalid = {**mapping, "axes": {**mapping["axes"], "steering": "Dial"}}
        with self.assertRaisesRegex(ValueError, "no Dial axis"):
            backend.configure_layout(invalid)
        backend.configure_layout(None)
        self.assertEqual(backend.profile, initial)
        self.assertEqual(backend.output.buttons, ())
        self.assertEqual(dict(backend.output.axes)["X"], 500)

    def test_deduplicates_live_reports_without_skipping_the_transition_from_safe(self):
        profile = replace(JoystickProfile(), axes=(AxisBinding("X", safe=.5),
                                                   AxisBinding("Y"), AxisBinding("Z"), AxisBinding("Rz")))
        backend = self.backend(profile)
        backend.start()
        self.addCleanup(backend.close)
        self.assertEqual(dict(backend.output.axes)["X"], 2000)
        backend.apply(NEUTRAL)
        self.assertEqual(dict(backend.output.axes)["X"], 1000)
        writes = len(self.sdk.reports)
        backend.apply(NEUTRAL)
        self.assertEqual(len(self.sdk.reports), writes)
        backend.reset()
        self.assertEqual(dict(backend.output.axes)["X"], 2000)

    def test_automatic_profile_maps_all_outputs_and_checks_the_device(self):
        backend = self.backend()
        backend.start()
        self.addCleanup(backend.close)
        mapping = json.loads((Path(__file__).resolve().parents[2] /
                              "protocol/fixtures/automatic-v1.json").read_text(encoding="utf-8"))
        backend.configure_layout(mapping)
        for name, button in mapping["buttons"].items():
            backend.apply(ControllerState(steering=.5, accelerator=.75, brake=.25,
                                          buttons=frozenset({name})))
            self.assertEqual(backend.output.buttons, (button,))
            self.assertEqual(dict(backend.output.axes)["X"], 2000)
        backend.configure_layout(None)
        self.assertFalse(backend.profile.automatic)
        self.assertEqual(backend.output.buttons, ())

        self.sdk.buttons = 8
        backend.close()
        small = self.backend(replace(JoystickProfile(), buttons=(1, 2, 3, 4, 5, 6, 7, 8, 0)))
        small.start()
        self.addCleanup(small.close)
        with self.assertRaisesRegex(ValueError, "exposes 8 buttons"):
            small.configure_layout(mapping)

    def test_camera_buttons_use_vjoy_without_changing_signed_steering_or_gear(self):
        root = Path(__file__).resolve().parents[2] / "protocol/fixtures"
        mapping = json.loads((root / "automatic-v1.json").read_text(encoding="utf-8"))
        pan = json.loads((root / "automatic-pan-v1.json").read_text(encoding="utf-8"))
        backend = self.backend()
        self.sdk.buttons = 14
        backend.start()
        self.addCleanup(backend.close)
        mapping["buttons"].update(pan["buttons"])
        with self.assertRaisesRegex(ValueError, "exposes 14 buttons"):
            backend.configure_layout(mapping)
        backend.close()
        self.sdk.buttons = 16
        backend.start()
        backend.configure_layout(mapping)
        for value, target, axis in [(-1, "camera_left", -1000), (1, "camera_right", 3000)]:
            backend.apply(ControllerState(steering=value, brake=.5,
                                          buttons=frozenset({"range_reverse", target})))
            self.assertEqual(dict(backend.output.axes)["X"], axis)
            self.assertEqual(backend.output.buttons, (2, pan["buttons"][target]))
        backend.reset()
        self.assertEqual(backend.output.buttons, ())

    def test_gear_pulses_repeat_with_a_release_between_them_and_preserve_axes(self):
        backend = self.backend()
        backend.start()
        self.addCleanup(backend.close)
        backend.apply(ControllerState(accelerator=.7, buttons=frozenset({"horn"})))
        self.assertTrue(backend.gear("gear_up"))
        self.assertTrue(backend.gear("gear_up"))
        self.assertEqual(backend.output.buttons, (2, 3))
        self.assertEqual(dict(backend.output.axes)["Y"], 150)
        self.seconds = .09
        backend.tick()
        self.assertEqual(backend.output.buttons, (3,))
        self.seconds = .15
        backend.tick()
        self.assertEqual(backend.output.buttons, (2, 3))
        backend.reset()
        self.seconds = .3
        backend.tick()
        self.assertEqual(backend.output.buttons, ())

    def test_native_driving_axes_use_the_v3_report_fields(self):
        self.sdk.axes = tuple((axis, AxisRange(1, 32767))
                              for axis in ("Steering", "Accelerator", "Brake", "Clutch"))
        profile = JoystickProfile(axes=tuple(AxisBinding(axis) for axis, _ in self.sdk.axes))
        backend = self.backend(profile)
        backend.start()
        self.addCleanup(backend.close)
        backend.apply(ControllerState(-1, 1, 0.5, 1))
        report = self.sdk.reports[-1]
        self.assertEqual((report.wSteering, report.wAccelerator, report.wBrake, report.wClutch),
                         (1, 32767, 16384, 32767))
        self.assertEqual(report.wAxisX, 0)

    def test_missing_driver_and_busy_device_never_fall_back_or_release_foreign_device(self):
        backend = VJoyBackend(JoystickProfile(), loader=lambda: (None, DriverProbe("Driver disabled")))
        with self.assertRaisesRegex(BackendError, "Driver disabled"):
            backend.start()
        self.assertIsNone(backend.output)
        self.sdk.device_status = DeviceStatus.BUSY
        backend = self.backend()
        with self.assertRaisesRegex(BackendError, "busy"):
            backend.start()
        backend.close()
        self.assertEqual(self.sdk.calls, [])

    def test_mapping_validation_releases_the_device_before_raising(self):
        self.sdk.buttons = 2
        backend = self.backend()
        with self.assertRaisesRegex(BackendError, "exposes 2"):
            backend.start()
        self.assertEqual(self.sdk.calls, [("acquire", 1), ("release", 1)])
        self.sdk.buttons = 128
        self.sdk.axes = ()
        with self.assertRaisesRegex(BackendError, "no X axis"):
            backend.start()
        self.assertEqual(self.sdk.calls[-2:], [("acquire", 1), ("release", 1)])

    def test_write_failure_still_attempts_neutral_and_releases_device(self):
        backend = self.backend()
        backend.start()
        self.sdk.fail_write = True
        with self.assertRaisesRegex(BackendError, "rejected output"):
            backend.apply(ControllerState(accelerator=1))
        with self.assertRaisesRegex(BackendError, "rejected output"):
            backend.close()
        self.assertEqual(self.sdk.calls[-2:], [("write", 1), ("release", 1)])
        self.assertIsNone(backend.output)

    def test_idle_ownership_loss_is_detected(self):
        backend = self.backend()
        backend.start()
        self.addCleanup(backend.close)
        self.sdk.device_status = DeviceStatus.MISSING
        self.seconds = 2
        with self.assertRaisesRegex(BackendError, "no longer owned"):
            backend.tick()

    def test_non_windows_probe_does_not_attempt_to_load_a_dll(self):
        with patch.object(vjoy.sys, "platform", "linux"), patch.object(vjoy, "VJoySdk") as sdk:
            probe = vjoy.probe_vjoy()
        self.assertFalse(probe.compatible)
        sdk.assert_not_called()


class VJoyReceiverTests(unittest.IsolatedAsyncioTestCase):
    async def test_dart_legacy_and_automatic_control_matrix_reaches_vjoy_reports(self):
        dart = os.environ.get('DRIVELINK_DART')
        if not dart:
            self.skipTest('Set DRIVELINK_DART to run the cross-platform control matrix')
        root = Path(__file__).resolve().parents[2]
        sdk = FakeVJoySdk(buttons=16)
        legacy, automatic = [], []

        def record(device, position):
            (automatic if backend.profile.automatic else legacy).append(
                (position.lButtons, position.wAxisX, position.wAxisY, position.wAxisZ),
            )
            return write(device, position)

        write = sdk.write
        sdk.write = record
        backend = VJoyBackend(JoystickProfile(), loader=lambda: (sdk, DriverProbe('Test SDK')))
        receiver = Receiver(ListenerConfig(0, 0, discovery_port=0), joystick=backend)
        stop = Event()
        worker = asyncio.create_task(receiver.run(stop))
        child = None
        try:
            async with asyncio.timeout(15):
                while receiver.tcp_port is None:
                    await asyncio.sleep(.01)
                qr = receiver.pairing.issue('192.168.1.10', receiver.tcp_port, receiver.identity.fingerprint)
                child = await asyncio.create_subprocess_exec(
                    dart, 'run', 'tool/control_matrix.dart', str(receiver.tcp_port), cwd=root / 'mobile_app',
                    stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE,
                )
                _, error = await child.communicate((qr + '\n').encode())
                self.assertEqual(child.returncode, 0, error.decode(errors='replace'))
                while receiver.snapshots.read().device is not None:
                    await asyncio.sleep(.01)
                self.assertEqual(receiver.snapshots.read().output.buttons, ())
            for reports, count in ((legacy, 9), (automatic, 16)):
                seen = {button for mask, *_ in reports for button in range(1, count + 1) if mask & (1 << (button - 1))}
                self.assertEqual(seen, set(range(1, count + 1)))
            self.assertTrue(any(x == 2000 and y == 160 for _, x, y, _ in legacy))
            self.assertTrue(any(x == 0 and y == 160 and z == -4 for _, x, y, z in automatic))
            range_mask = (1 << 0) | (1 << 1) | (1 << 9)
            self.assertTrue(all((mask & range_mask).bit_count() <= 1 for mask, *_ in automatic))
        finally:
            if child is not None and child.returncode is None:
                child.kill()
                await child.communicate()
            stop.set()
            await asyncio.wait_for(worker, 4)

    async def test_disconnect_applies_profile_safe_positions_through_backend(self):
        sdk = FakeVJoySdk()
        profile = replace(JoystickProfile(), axes=(AxisBinding("X", safe=-.5),
                                                   AxisBinding("Y"), AxisBinding("Z", safe=.75), AxisBinding("Rz")))
        backend = VJoyBackend(profile, loader=lambda: (sdk, DriverProbe("Test SDK")))
        receiver = Receiver(ListenerConfig(0, 0, discovery_port=0), joystick=backend)
        stop = Event()
        worker = asyncio.create_task(receiver.run(stop))
        writer = None
        try:
            async with asyncio.timeout(4):
                while receiver.snapshots.read().tcp_port is None:
                    await asyncio.sleep(.01)
                reader, writer = await pinned_connect(LOOPBACK, receiver.tcp_port, receiver.identity.fingerprint)
                writer.write(wire.encode({"type": "hello", "version": 2, "name": "Test", "code": receiver.pairing_code}))
                await writer.drain()
                welcome = wire.decode(await reader.readline())
                frame = wire.encode_input(
                    bytes.fromhex(welcome["session"]), bytes.fromhex(welcome["key"]),
                    1, int(monotonic() * 1000),
                    ControllerState(.8, .9, .4, .3, frozenset({"horn"})),
                )
                with socket.socket(socket.AF_INET, socket.SOCK_DGRAM) as udp:
                    udp.sendto(frame, (LOOPBACK, welcome["udp_port"]))
                while receiver.snapshots.read().packet_rate == 0:
                    await asyncio.sleep(.01)
                self.assertEqual(receiver.snapshots.read().output.buttons, (3,))
                writer.close()
                await writer.wait_closed()
                while receiver.snapshots.read().device is not None:
                    await asyncio.sleep(.01)
                snapshot = receiver.snapshots.read()
                self.assertEqual(snapshot.controller, NEUTRAL)
                self.assertEqual(snapshot.output.buttons, ())
                self.assertEqual(dict(snapshot.output.axes), {"X": 0, "Y": 10, "Z": 4, "Rz": 0, "Slider": 50})
        finally:
            if writer is not None:
                writer.close()
                with contextlib.suppress(OSError):
                    await writer.wait_closed()
            stop.set()
            await asyncio.wait_for(worker, 3)
        self.assertEqual(sdk.calls[-1], ("release", 1))
