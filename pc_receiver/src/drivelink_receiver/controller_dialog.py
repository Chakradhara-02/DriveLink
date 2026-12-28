import os
import platform
import sys
from collections.abc import Callable
from pathlib import Path

from PySide6.QtCore import QProcess, Qt, QTimer
from PySide6.QtWidgets import (
    QCheckBox, QComboBox, QDialog, QDialogButtonBox, QDoubleSpinBox,
    QFormLayout, QGridLayout, QGroupBox, QHBoxLayout, QLabel, QPlainTextEdit,
    QPushButton, QSpinBox, QTabWidget, QVBoxLayout, QWidget,
)

from .controller_state import BUTTONS, ReceiverSnapshot
from .joystick_profile import AXIS_FIELDS, AXIS_INPUTS, AxisBinding, JoystickProfile
from .vjoy import DriverProbe, probe_vjoy


def _text(text: str = "") -> QLabel:
    label = QLabel(text)
    label.setTextFormat(Qt.TextFormat.PlainText)
    label.setWordWrap(True)
    return label


class ControllerDialog(QDialog):
    """Read native capabilities and edit the profile while the receiver is stopped."""

    def __init__(
        self, parent: QWidget, backend: str, profile: JoystickProfile,
        snapshot: Callable[[], ReceiverSnapshot], *, running: bool,
        cached_probe: DriverProbe | None = None,
    ) -> None:
        super().__init__(parent)
        self.setWindowTitle("Controller Diagnostics")
        self.resize(700, 600)
        self.backend = backend
        self.profile = profile
        self.probe = cached_probe
        self._snapshot = snapshot
        self._running = running
        root = QVBoxLayout(self)
        tabs = QTabWidget()
        root.addWidget(tabs, 1)
        tabs.addTab(self._hardware_page(), "Hardware and output")
        tabs.addTab(self._mapping_page(), "Mappings")
        self._message = _text()
        root.addWidget(self._message)
        standard = QDialogButtonBox.StandardButton
        actions = QDialogButtonBox(standard.Close if running else standard.Save | standard.Cancel)
        actions.accepted.connect(self._save)
        actions.rejected.connect(self.reject)
        root.addWidget(actions)
        if running:
            self._message.setText("Stop the receiver to refresh hardware or change mappings.")
            self._show_probe()
        else:
            self._refresh_probe()
        self._render_output()
        timer = QTimer(self)
        timer.setInterval(100)
        timer.timeout.connect(self._render_output)
        timer.start()

    def _hardware_page(self) -> QWidget:
        page = QWidget()
        layout = QVBoxLayout(page)
        os_label = platform.platform(aliased=True)
        if sys.platform == "win32":
            os_label = f"Windows build {sys.getwindowsversion().build} · {platform.machine()}"
        layout.addWidget(_text(os_label))
        self._driver = _text()
        self._driver.setTextInteractionFlags(Qt.TextInteractionFlag.TextSelectableByMouse)
        layout.addWidget(self._driver)
        self._devices = QPlainTextEdit()
        self._devices.setReadOnly(True)
        self._devices.setAccessibleName("Detected vJoy device capabilities")
        layout.addWidget(self._devices, 1)
        output = QGroupBox("Last accepted vJoy report")
        output_layout = QVBoxLayout(output)
        self._live_axes = _text()
        self._live_buttons = _text()
        output_layout.addWidget(self._live_axes)
        output_layout.addWidget(self._live_buttons)
        layout.addWidget(output)
        tools = QHBoxLayout()
        refresh = QPushButton("Refresh driver and devices")
        refresh.setEnabled(not self._running)
        refresh.clicked.connect(self._refresh_probe)
        tools.addWidget(refresh)
        tools.addStretch()
        game_controllers = QPushButton("Open Game Controllers")
        game_controllers.setEnabled(sys.platform == "win32")
        game_controllers.clicked.connect(self._open_game_controllers)
        tools.addWidget(game_controllers)
        layout.addLayout(tools)
        return page

    def _mapping_page(self) -> QWidget:
        page = QWidget()
        layout = QVBoxLayout(page)
        form = QFormLayout()
        self._backend = QComboBox()
        self._backend.addItem("Mock (development)", "mock")
        self._backend.addItem("vJoy", "vjoy")
        self._backend.setCurrentIndex(self._backend.findData(self.backend))
        self._backend.setEnabled(not self._running)
        self._backend.currentIndexChanged.connect(self._update_mapping_enabled)
        form.addRow("Output backend", self._backend)
        self._device = QComboBox()
        form.addRow("vJoy device", self._device)
        layout.addLayout(form)

        self._mappings = QGroupBox("vJoy axis mappings")
        axes = QGridLayout(self._mappings)
        for column, title in enumerate(("Mobile input", "vJoy axis", "Invert", "Safe input")):
            axes.addWidget(_text(title), 0, column)
        self._axis_fields = []
        for row, (name, binding) in enumerate(zip(AXIS_INPUTS, self.profile.axes, strict=True), 1):
            axis = QComboBox()
            axis.setAccessibleName(f"{name} axis")
            axis.addItem("Off", None)
            for option in AXIS_FIELDS:
                axis.addItem(option, option)
            axis.setCurrentIndex(axis.findData(binding.axis))
            invert = QCheckBox()
            invert.setAccessibleName(f"Invert {name}")
            invert.setChecked(binding.inverted)
            safe = QDoubleSpinBox()
            safe.setAccessibleName(f"{name} safe input")
            safe.setRange(-100 if name == "steering" else 0, 100)
            safe.setSuffix(" %")
            safe.setDecimals(2)
            safe.setValue(binding.safe * 100)
            axes.addWidget(_text(name.capitalize()), row, 0)
            axes.addWidget(axis, row, 1)
            axes.addWidget(invert, row, 2)
            axes.addWidget(safe, row, 3)
            self._axis_fields.append((axis, invert, safe))
        layout.addWidget(self._mappings)

        self._button_group = QGroupBox("vJoy button mappings")
        buttons = QGridLayout(self._button_group)
        self._button_fields = []
        for index, (name, value) in enumerate(zip(BUTTONS, self.profile.buttons, strict=True)):
            label = name.replace("_", " ").capitalize()
            button = QSpinBox()
            button.setAccessibleName(f"{label} button")
            button.setRange(0, 128)
            button.setSpecialValueText("Off")
            button.setValue(value)
            row, column = divmod(index, 3)
            buttons.addWidget(_text(label), row, column * 2)
            buttons.addWidget(button, row, column * 2 + 1)
            self._button_fields.append(button)
        layout.addWidget(self._button_group)
        layout.addWidget(_text(
            "Safe input uses the mobile axis scale before inversion. All buttons release on disconnect."
        ))
        layout.addStretch()
        self._update_mapping_enabled()
        return page

    def _update_mapping_enabled(self) -> None:
        enabled = not self._running and self._backend.currentData() == "vjoy"
        for widget in (self._device, self._mappings, self._button_group):
            widget.setEnabled(enabled)

    def _refresh_probe(self) -> None:
        self.probe = probe_vjoy()
        self._show_probe()

    def _show_probe(self) -> None:
        selected = self._device.currentData() or self.profile.device
        self._device.clear()
        if self.probe is None:
            self._driver.setText("Stop the receiver to inspect installed vJoy hardware.")
            self._devices.setPlainText("")
            self._device.addItem(f"Device {selected}", selected)
            return
        probe = self.probe
        version = ""
        if probe.sdk_version or probe.driver_version:
            version = f"\nSDK 0x{probe.sdk_version or 0:04X} · driver 0x{probe.driver_version or 0:04X}"
        location = f"\n{probe.path}" if probe.path else ""
        self._driver.setText(probe.message + version + location)
        lines = []
        for device in probe.devices:
            status = device.status.name.lower()
            self._device.addItem(f"Device {device.id} · {status}", device.id)
            axes = ", ".join(f"{name}: {bounds.minimum}…{bounds.maximum}" for name, bounds in device.axes)
            lines.append(f"Device {device.id} · {status} · {device.buttons} buttons\n{axes or 'No readable axes'}")
        if self._device.findData(selected) == -1:
            self._device.addItem(f"Device {selected} · unavailable", selected)
        self._device.setCurrentIndex(self._device.findData(selected))
        self._devices.setPlainText("\n\n".join(lines) or "No configured vJoy devices detected.")

    def _render_output(self) -> None:
        snapshot = self._snapshot()
        report = snapshot.output
        if report is None:
            self._live_axes.setText(snapshot.driver_status)
            self._live_buttons.setText("No native output report.")
            return
        axes = "   ".join(f"{name}: {value}" for name, value in report.axes)
        self._live_axes.setText(f"Device {report.device} · {axes}")
        buttons = ", ".join(map(str, report.buttons))
        self._live_buttons.setText(f"Pressed buttons: {buttons or 'none'}")

    def _open_game_controllers(self) -> None:
        control = Path(os.environ.get("SystemRoot", r"C:\Windows")) / "System32" / "control.exe"
        opened, _ = QProcess.startDetached(str(control), ["joy.cpl"])
        if not opened:
            self._message.setText("Could not open Windows Game Controllers.")

    def _save(self) -> None:
        try:
            profile = JoystickProfile(
                self._device.currentData(),
                tuple(AxisBinding(axis.currentData(), invert.isChecked(), safe.value() / 100)
                      for axis, invert, safe in self._axis_fields),
                tuple(button.value() for button in self._button_fields),
            )
        except ValueError as error:
            self._message.setText(str(error))
            return
        self.backend = self._backend.currentData()
        self.profile = profile
        self.accept()
