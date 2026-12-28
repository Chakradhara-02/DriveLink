import os
import socket
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path
from time import monotonic
from unittest.mock import patch

os.environ.setdefault("QT_QPA_PLATFORM", "offscreen")
try:
    from PySide6.QtCore import QSettings, Qt
    from PySide6.QtTest import QTest
    from PySide6.QtWidgets import QApplication
except ImportError:
    QApplication = None

from drivelink_receiver.configuration import LOOPBACK
from drivelink_receiver.controller_state import ControllerOutput, ReceiverSnapshot
from drivelink_receiver.joystick_profile import AxisRange, JoystickProfile
from drivelink_receiver.vjoy import Device, DeviceStatus, DriverProbe


@unittest.skipIf(QApplication is None, "requires the desktop extra")
class DesktopTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.app = QApplication.instance() or QApplication([])

    def test_window_starts_stops_and_closes_server(self):
        from drivelink_receiver.desktop import DiagnosticHandler, ReceiverWindow

        with tempfile.TemporaryDirectory() as directory:
            settings = QSettings(str(Path(directory) / "desktop.ini"), QSettings.Format.IniFormat)
            window = ReceiverWindow(DiagnosticHandler(), settings)
            window.show()
            try:
                window._tcp.setValue(self._port(socket.SOCK_STREAM))
                window._udp.setValue(self._port(socket.SOCK_DGRAM))
                QTest.mouseClick(window._start, Qt.MouseButton.LeftButton)
                self._wait(lambda: window._service.text() == "Listening")
                self.assertRegex(window._code.text(), r"^\d{8}$")
                self.assertEqual(window._rate.text(), "0 pkt/s")
                with subprocess.Popen(
                    [
                        sys.executable, "-m", "drivelink_receiver.demo_client",
                        "--tcp-port", str(window._tcp.value()),
                        "--ticket", window._worker.receiver.identity.ticket,
                        "--duration", "2",
                    ],
                    stdout=subprocess.PIPE,
                    stderr=subprocess.PIPE,
                ) as sender:
                    try:
                        self._wait(lambda: window._rate.text() != "0 pkt/s" and "ms" in window._latency.text())
                        self.assertIn("DriveLink Demo Phone", window._device.text())
                        self.assertIn("ms", window._latency.text())
                        self.assertNotEqual(window._axes["accelerator"]._value.text(), "0%")
                        self.assertTrue(window._buttons["headlights"].property("pressed"))
                        _, error = sender.communicate(timeout=5)
                        self.assertEqual(sender.returncode, 0, error.decode(errors="replace"))
                    finally:
                        if sender.poll() is None:
                            sender.kill()
                            sender.wait(timeout=5)
                self._wait(lambda: window._device.text() == "Disconnected")
                self.assertEqual(window._axes["accelerator"]._value.text(), "0%")
                self.assertFalse(window._buttons["headlights"].property("pressed"))
                QTest.mouseClick(window._stop, Qt.MouseButton.LeftButton)
                self._wait(lambda: window._service.text() == "Stopped")
                self.assertEqual(window._driver.text(), "Mock · inactive")
                QTest.mouseClick(window._start, Qt.MouseButton.LeftButton)
                self._wait(lambda: window._service.text() == "Listening")
                window.close()
                self._wait(lambda: not window.isVisible())
                self.assertIsNone(window._worker)
            finally:
                window.shutdown()
                window.close()

    def test_controller_diagnostics_lists_capabilities_and_edits_profile(self):
        from drivelink_receiver.controller_dialog import ControllerDialog

        probe = DriverProbe(
            "Matching driver", sdk_version=0x0222, driver_version=0x0222,
            devices=(Device(2, DeviceStatus.FREE, (("X", AxisRange(1, 32767)),), 16),),
            compatible=True,
        )
        snapshot = ReceiverSnapshot(
            driver_status="vJoy · device 2", output=ControllerOutput(2, (("X", 16384),), (3,))
        )
        with patch("drivelink_receiver.controller_dialog.probe_vjoy", return_value=probe):
            window = ControllerDialog(None, "mock", JoystickProfile(), lambda: snapshot, running=False)
        window.show()
        QTest.qWait(30)
        try:
            self.assertIn("X: 1…32767", window._devices.toPlainText())
            self.assertIn("X: 16384", window._live_axes.text())
            self.assertIn("Pressed buttons: 3", window._live_buttons.text())
            window._backend.setCurrentIndex(window._backend.findData("vjoy"))
            window._device.setCurrentIndex(window._device.findData(2))
            window._axis_fields[0][2].setValue(-20)
            window._save()
            self.assertEqual(window.backend, "vjoy")
            self.assertEqual(window.profile.device, 2)
            self.assertEqual(window.profile.axes[0].safe, -.2)
        finally:
            window.close()

    def test_vjoy_selection_with_absent_driver_stops_without_using_mock(self):
        from drivelink_receiver.desktop import DiagnosticHandler, ReceiverWindow

        with tempfile.TemporaryDirectory() as directory:
            settings = QSettings(str(Path(directory) / "desktop.ini"), QSettings.Format.IniFormat)
            settings.setValue("controller/backend", "vjoy")
            window = ReceiverWindow(DiagnosticHandler(), settings)
            try:
                window._tcp.setValue(self._port(socket.SOCK_STREAM))
                window._udp.setValue(self._port(socket.SOCK_DGRAM))
                with patch("drivelink_receiver.desktop.VJoyBackend") as factory:
                    from drivelink_receiver.vjoy import VJoyBackend
                    factory.return_value = VJoyBackend(
                        JoystickProfile(), loader=lambda: (None, DriverProbe("No vJoy driver available"))
                    )
                    window._start_server()
                    self._wait(lambda: window._worker is None)
                self.assertIn("No vJoy driver available", window.statusBar().currentMessage())
                self.assertEqual(window._service.text(), "Stopped")
                self.assertEqual(window._driver.text(), "vJoy · inactive")
            finally:
                window.shutdown()
                window.close()

    def _wait(self, condition):
        deadline = monotonic() + 4
        while not condition() and monotonic() < deadline:
            QTest.qWait(25)
        self.assertTrue(condition(), "UI did not reach the expected state")

    @staticmethod
    def _port(sock_type):
        with socket.socket(socket.AF_INET, sock_type) as sock:
            sock.bind((LOOPBACK, 0))
            return sock.getsockname()[1]
