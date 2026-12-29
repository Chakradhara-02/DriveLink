import logging
import sys
from queue import Empty, Full, Queue
from pathlib import Path

from PySide6.QtCore import QSettings, Qt, QTimer
from PySide6.QtGui import QCloseEvent
from PySide6.QtNetwork import QAbstractSocket, QNetworkInterface
from PySide6.QtWidgets import (
    QApplication, QButtonGroup, QCheckBox, QComboBox, QFileDialog, QFrame, QGridLayout, QHBoxLayout, QLabel,
    QMainWindow, QMenu, QPlainTextEdit, QProgressBar, QPushButton, QScrollArea,
    QSpinBox, QStackedWidget, QStyle, QSystemTrayIcon, QVBoxLayout, QWidget,
)

from .automatic_controls import AUTOMATIC_BUTTONS, PAN_BUTTONS
from .configuration import LOOPBACK, ListenerConfig, private_ipv4
from .controller_dialog import ControllerDialog
from .controller_state import BUTTONS, ReceiverSnapshot
from .joystick_profile import JoystickProfile
from .pairing_dialog import PairingDialog
from .vjoy import DriverProbe, VJoyBackend, probe_vjoy
from .worker import ReceiverWorker

logger = logging.getLogger(__name__)

STYLE = """
QWidget { background: #141619; color: #eef0f1; font: 13px 'Segoe UI'; }
QFrame#rail { background: #1b1e22; border-right: 1px solid #30353a; }
QFrame#card { background: #1c1f23; border: 1px solid #33383e; border-radius: 8px; }
QLabel#pageTitle { font-size: 30px; font-weight: 700; }
QPushButton#nav { text-align: left; background: transparent; border-color: transparent; }
QPushButton#nav:hover { background: #272c32; }
QPushButton#nav:checked { background: #293641; color: #b2dbed; border-color: #425666; }
QLabel, QCheckBox { background: transparent; }
QLabel#brand { font-size: 29px; font-weight: 750; }
QLabel#section { font-size: 16px; font-weight: 700; }
QLabel#muted { color: #adbad0; }
QLabel#metric { font-size: 21px; font-weight: 700; }
QLabel#service { color: #a9c2e9; font-weight: 700; }
QLabel#service[running="true"] { color: #6be0b1; }
QLabel#buttonInput { background: #141b27; border: 1px solid #344157;
                      border-radius: 6px; padding: 6px; color: #b9c6da; }
QLabel#buttonInput[pressed="true"] { background: #294b84; border-color: #74a6ff;
                                     color: #ffffff; font-weight: 700; }
QPushButton, QSpinBox, QComboBox, QPlainTextEdit {
    background: #141b27; border: 1px solid #3a4962; border-radius: 7px; padding: 6px 10px;
}
QPushButton { min-height: 24px; font-weight: 650; }
QPushButton#primary { background: #a5d7eb; border-color: #bcdfed; color: #182228; }
QPushButton#primary:disabled { background: #30363d; border-color: #3a4148; color: #a2aeb9; }
QPushButton:hover { background: #31496e; }
QPushButton:focus, QSpinBox:focus, QPlainTextEdit:focus { border-color: #80aeff; }
QPushButton:disabled, QSpinBox:disabled, QCheckBox:disabled { color: #8390a7; }
QCheckBox { spacing: 8px; }
QCheckBox::indicator { width: 14px; height: 14px; border: 1px solid #7890b4;
                       border-radius: 3px; background: #141b27; }
QCheckBox::indicator:checked { background: #6d9dff; border-color: #c0d7ff; }
QCheckBox::indicator:disabled { border-color: #48566c; }
QProgressBar { background: #111824; border: 1px solid #344157; border-radius: 4px; }
QProgressBar::chunk { background: #6d9dff; border-radius: 3px; }
QPlainTextEdit { font: 12px 'Consolas'; selection-background-color: #315ca7; }
"""


def _label(text: str, role: str = "") -> QLabel:
    label = QLabel(text)
    label.setObjectName(role)
    label.setTextFormat(Qt.TextFormat.PlainText)
    return label


def _card(title: str) -> tuple[QFrame, QVBoxLayout]:
    frame = QFrame()
    frame.setObjectName("card")
    layout = QVBoxLayout(frame)
    layout.setContentsMargins(14, 11, 14, 11)
    layout.setSpacing(7)
    layout.addWidget(_label(title, "section"))
    return frame, layout


def _set_flag(widget: QWidget, name: str, value: bool) -> None:
    if widget.property(name) != value:
        widget.setProperty(name, value)
        widget.style().unpolish(widget)
        widget.style().polish(widget)


class DiagnosticHandler(logging.Handler):
    def __init__(self) -> None:
        super().__init__(logging.INFO)
        self.messages: Queue[str] = Queue(maxsize=500)
        self.setFormatter(logging.Formatter(
            "%(asctime)s  %(levelname)-7s  %(message)s", datefmt="%H:%M:%S"
        ))

    def emit(self, record: logging.LogRecord) -> None:
        try:
            self.messages.put_nowait(self.format(record))
        except Full:
            pass


class AxisDisplay(QWidget):
    def __init__(self, name: str, signed: bool = False) -> None:
        super().__init__()
        self._signed = signed
        self._value = _label("")
        self._bar = self._meter(f"{name} right" if signed else name)
        layout = QGridLayout(self)
        layout.setContentsMargins(0, 0, 0, 0)
        layout.setVerticalSpacing(4)
        layout.addWidget(_label(name, "muted"), 0, 0)
        layout.addWidget(self._value, 0, 1, Qt.AlignmentFlag.AlignRight)
        if signed:
            self._left = self._meter(f"{name} left")
            self._left.setInvertedAppearance(True)
            meters = QHBoxLayout()
            meters.setSpacing(3)
            meters.addWidget(self._left)
            meters.addWidget(self._bar)
            layout.addLayout(meters, 1, 0, 1, 2)
        else:
            layout.addWidget(self._bar, 1, 0, 1, 2)
        self.update_value(0)

    @staticmethod
    def _meter(name: str) -> QProgressBar:
        bar = QProgressBar()
        bar.setAccessibleName(name)
        bar.setRange(0, 100)
        bar.setTextVisible(False)
        bar.setFixedHeight(9)
        return bar

    def update_value(self, value: float) -> None:
        text = f"{value:+.2f}" if self._signed else f"{value:.0%}"
        if self._value.text() != text:
            self._value.setText(text)
        self._update_bar(self._bar, value)
        if self._signed:
            self._update_bar(self._left, -value)

    @staticmethod
    def _update_bar(bar: QProgressBar, value: float) -> None:
        position = round(max(0, value) * 100)
        if bar.value() != position:
            bar.setValue(position)


class ReceiverWindow(QMainWindow):
    def __init__(self, diagnostics: DiagnosticHandler, settings: QSettings) -> None:
        super().__init__()
        self._diagnostics = diagnostics
        self._settings = settings
        self._worker: ReceiverWorker | None = None
        self._backend = settings.value("controller/backend", "mock")
        if self._backend not in ("mock", "vjoy"):
            self._backend = "mock"
        self._profile_error = None
        try:
            self._profile = JoystickProfile.from_json(settings.value("controller/profile", "{}"))
        except ValueError as error:
            self._profile = JoystickProfile()
            self._profile_error = str(error)
        self._controller_probe: DriverProbe | None = None
        self._stopping = False
        self._closing = False
        self._qr_pending = False
        self._restart_for_pairing = False
        self._last_render = None
        self.setWindowTitle("DriveLink Receiver")
        self.resize(1000, 730)
        self.setMinimumSize(660, 490)
        self.setStyleSheet(STYLE)
        self._build_ui()
        self._timer = QTimer(self)
        self._timer.setInterval(100)
        self._timer.timeout.connect(self._refresh)
        self._timer.start()
        self._render(self._snapshot())
        logger.info("Desktop receiver ready. Selected controller backend: %s.", self._backend)
        QTimer.singleShot(0, self._probe_idle_controller)

    def _build_ui(self) -> None:
        shell = QWidget()
        self.setCentralWidget(shell)
        outer = QHBoxLayout(shell)
        outer.setContentsMargins(0, 0, 0, 0)
        outer.setSpacing(0)
        rail = QFrame(objectName="rail")
        rail.setFixedWidth(174)
        nav = QVBoxLayout(rail)
        nav.setContentsMargins(13, 21, 13, 14)
        nav.setSpacing(5)
        nav.addWidget(_label("DriveLink", "brand"))
        nav.addSpacing(19)
        self._pages = QStackedWidget()
        self._navigation = QButtonGroup(self)
        for index, title in enumerate(("Overview", "Controller", "Pairing", "Profiles", "Settings", "Diagnostics")):
            button = QPushButton(title, objectName="nav")
            button.setCheckable(True)
            self._navigation.addButton(button, index)
            nav.addWidget(button)
        self._navigation.button(0).setChecked(True)
        self._navigation.idClicked.connect(self._pages.setCurrentIndex)
        nav.addStretch()
        self._service = _label("Stopped", "service")
        nav.addWidget(self._service)
        outer.addWidget(rail)
        outer.addWidget(self._pages, 1)

        def action(label, callback, primary=False):
            button = QPushButton(label, objectName="primary" if primary else "")
            button.clicked.connect(callback)
            return button

        overview = self._page("Overview")
        summary, info = _card("Mobile connection")
        metrics = QGridLayout()
        self._device = self._metric(metrics, 0, "Paired Android")
        self._driver = self._metric(metrics, 1, "Controller output")
        info.addLayout(metrics)
        self._connection_help = _label("", "muted")
        self._connection_help.setWordWrap(True)
        info.addWidget(self._connection_help)
        self._start = action("Start server", self._start_server, True)
        self._stop = action("Stop server", self._stop_server)
        self._quick_pair = action("Start LAN and show QR", self._start_pairing)
        buttons_row = QHBoxLayout()
        for widget in (self._start, self._stop, self._quick_pair):
            buttons_row.addWidget(widget)
        buttons_row.addStretch()
        info.addLayout(buttons_row)
        overview.addWidget(summary)
        paths, paths_layout = _card("Connect over Wi-Fi or USB")
        for label, description, destination in (
            ("Wi-Fi pairing", "Use the PC’s private network and scan its pairing code.", 2),
            ("USB tethering", "Enable USB tethering on Android, then select the USB adapter here.", 4),
        ):
            row = QHBoxLayout()
            caption = _label(description, "muted")
            caption.setWordWrap(True)
            row.addWidget(caption, 1)
            row.addWidget(action(label, lambda _checked=False, page=destination: self._navigation.button(page).click()))
            paths_layout.addLayout(row)
        overview.addWidget(paths)
        overview.addStretch()

        controller = self._page("Controller")
        self._controller_setup = action("Controller diagnostics", self._open_controller)
        controller.addWidget(self._controller_setup, alignment=Qt.AlignmentFlag.AlignLeft)
        axes, axes_layout = _card("Analog inputs")
        self._axes = {}
        for name in ("steering", "accelerator", "brake", "clutch"):
            axis = AxisDisplay(name.capitalize(), signed=name == "steering")
            self._axes[name] = axis
            axes_layout.addWidget(axis)
        controller.addWidget(axes)
        buttons, buttons_layout = _card("Button inputs")
        grid = QGridLayout()
        self._buttons = {}
        names = tuple(dict.fromkeys((*BUTTONS, *AUTOMATIC_BUTTONS, *PAN_BUTTONS)))
        for index, name in enumerate(names):
            badge = _label(name.replace("_", " ").capitalize(), "buttonInput")
            badge.setAlignment(Qt.AlignmentFlag.AlignCenter)
            grid.addWidget(badge, index // 4, index % 4)
            self._buttons[name] = badge
        buttons_layout.addLayout(grid)
        controller.addWidget(buttons)
        self._output = _label("Native vJoy output is unavailable.", "muted")
        self._output.setWordWrap(True)
        controller.addWidget(self._output)
        controller.addStretch()

        pairing = self._page("Pairing")
        instructions = _label("On Android, open PC connection. Scan the QR code or enter the PC address and copied ticket. On USB, enable USB tethering on Android and choose the tethered interface in Settings.", "muted")
        instructions.setWordWrap(True)
        pairing.addWidget(instructions)
        connect, connect_layout = _card("Pair this phone")
        self._pair_help = _label("", "muted")
        self._pair_help.setWordWrap(True)
        connect_layout.addWidget(self._pair_help)
        self._pair_qr = action("Show pairing QR", self._start_pairing, True)
        self._copy_ticket = action("Copy pairing ticket", self._copy_pairing_ticket)
        self._code = _label("—", "metric")
        self._code.setTextInteractionFlags(Qt.TextInteractionFlag.TextSelectableByMouse)
        row = QHBoxLayout()
        for widget in (self._pair_qr, self._copy_ticket, self._code):
            row.addWidget(widget)
        row.addStretch()
        connect_layout.addLayout(row)
        pairing.addWidget(connect)
        pairing.addStretch()

        profiles = self._page("Profiles")
        profile, profile_layout = _card("Windows vJoy mapping")
        self._profile_summary = _label("", "muted")
        profile_layout.addWidget(self._profile_summary)
        self._edit_profile = action("Edit mapping", self._open_controller, True)
        self._import_profile = action("Import JSON", self._load_profile)
        row = QHBoxLayout()
        for widget in (self._edit_profile, self._import_profile, action("Export JSON", self._save_profile)):
            row.addWidget(widget)
        row.addStretch()
        profile_layout.addLayout(row)
        profiles.addWidget(profile)
        profiles.addStretch()

        settings = self._page("Settings")
        network, network_layout = _card("Network interface")
        self._tcp = self._port("tcp", ListenerConfig().tcp_port)
        self._udp = self._port("udp", ListenerConfig().udp_port)
        self._allow_lan = QCheckBox("Allow LAN connections")
        self._allow_lan.toggled.connect(self._show_binding)
        self._interface = QComboBox()
        self._interface.setAccessibleName("LAN IPv4 interface")
        self._ipv4 = _label("", "muted")
        self._ipv4.setWordWrap(True)
        self._rescan = action("Refresh interfaces", self._refresh_interfaces)
        self._refresh_interfaces()
        self._binding = _label("", "muted")
        self._show_binding(False)
        grid = QGridLayout()
        grid.addWidget(self._allow_lan, 0, 0, 1, 2)
        grid.addWidget(self._interface, 1, 0)
        grid.addWidget(self._rescan, 1, 1)
        for row, title, control in ((2, "TCP port", self._tcp), (3, "UDP port", self._udp)):
            label = _label(title)
            label.setBuddy(control)
            grid.addWidget(label, row, 0)
            grid.addWidget(control, row, 1)
        grid.setColumnStretch(0, 1)
        network_layout.addLayout(grid)
        network_layout.addWidget(self._ipv4)
        network_layout.addWidget(self._binding)
        settings.addWidget(network)
        settings.addStretch()

        diagnostics = self._page("Diagnostics")
        metrics = QGridLayout()
        self._latency = self._metric(metrics, 0, "Connection RTT")
        self._rate = self._metric(metrics, 1, "Incoming packets")
        diagnostics.addLayout(metrics)
        self._logs = QPlainTextEdit(readOnly=True)
        self._logs.setMaximumBlockCount(500)
        diagnostics.addWidget(self._logs, 1)
        diagnostics.addWidget(action("Clear logs", self._clear_logs), alignment=Qt.AlignmentFlag.AlignRight)
        self._setup_tray(nav)

    def _page(self, title: str) -> QVBoxLayout:
        scroll = QScrollArea(widgetResizable=True, frameShape=QFrame.Shape.NoFrame)
        contents = QWidget()
        layout = QVBoxLayout(contents)
        layout.setContentsMargins(26, 22, 26, 24)
        layout.setSpacing(14)
        scroll.setWidget(contents)
        self._pages.addWidget(scroll)
        layout.addWidget(_label(title, "pageTitle"))
        return layout

    def _refresh_interfaces(self) -> None:
        adapter_role = Qt.ItemDataRole.UserRole + 1
        selected = self._interface.currentData(adapter_role) or self._settings.value("network/adapter")
        addresses = self._local_addresses()
        self._interface.clear()
        self._interface.addItem("Choose Wi-Fi, Ethernet or USB adapter")
        adapters = {entry.ip().toString(): (interface.name(), interface.humanReadableName())
                    for interface in QNetworkInterface.allInterfaces() for entry in interface.addressEntries()}
        for address in addresses:
            if private_ipv4(address):
                identifier, label = adapters.get(address, (address, ""))
                self._interface.addItem(f"{label} · {address}" if label else address, address)
                self._interface.setItemData(self._interface.count() - 1, identifier, adapter_role)
        index = self._interface.findData(selected, adapter_role) if selected else -1
        if index > 0:
            self._interface.setCurrentIndex(index)
        elif not selected and self._interface.count() == 2:
            self._interface.setCurrentIndex(1)
        self._ipv4.setText("Local interfaces  " + ", ".join(addresses))

    def _start_pairing(self) -> None:
        if self._worker is not None:
            if self._stopping or self._worker.receiver.tcp_port is None:
                return
            if self._allow_lan.isChecked():
                self._show_pairing_qr()
            else:
                self._restart_for_pairing = True
                self._stop_server()
            return
        self._refresh_interfaces()
        self._allow_lan.setChecked(True)
        if not self._interface.currentData():
            self._navigation.button(4).click()
            message = ("Choose the Windows adapter connected to your phone, then select Show pairing QR."
                       if self._interface.count() > 1 else
                       "No private adapter found. Connect Wi-Fi or enable USB tethering, then refresh interfaces.")
            self.statusBar().showMessage(message)
            return
        self._qr_pending = True
        self._navigation.button(2).click()
        self._start_server()
        if self._worker is None:
            self._qr_pending = False

    def _load_profile(self) -> None:
        path, _ = QFileDialog.getOpenFileName(self, "Import vJoy profile", filter="JSON profiles (*.json)")
        if not path:
            return
        try:
            profile = JoystickProfile.load(Path(path))
        except (OSError, ValueError) as error:
            self.statusBar().showMessage(f"Could not import profile: {error}")
            return
        self._profile = profile
        self._profile_error = None
        self._settings.setValue("controller/profile", profile.to_json())
        self._last_render = None
        self._refresh()

    def _save_profile(self) -> None:
        path, _ = QFileDialog.getSaveFileName(self, "Export vJoy profile", "drivelink-vjoy.json", "JSON profiles (*.json)")
        if not path:
            return
        try:
            Path(path).write_text(self._profile.to_json(), encoding="utf-8")
        except OSError as error:
            self.statusBar().showMessage(f"Could not export profile: {error}")
        else:
            self.statusBar().showMessage("Profile exported")

    def _setup_tray(self, nav: QVBoxLayout) -> None:
        self._tray = None
        if not QSystemTrayIcon.isSystemTrayAvailable():
            return
        icon = self.style().standardIcon(QStyle.StandardPixmap.SP_ComputerIcon)
        self.setWindowIcon(icon)
        self._tray = QSystemTrayIcon(icon, self)
        self._tray.setToolTip("DriveLink Receiver")
        menu = QMenu(self)
        menu.addAction("Show receiver", self._restore_window)
        menu.addAction("Quit receiver", self._quit_from_tray)
        self._tray.setContextMenu(menu)
        minimize = QPushButton("Send to tray")
        minimize.clicked.connect(self._send_to_tray)
        nav.addWidget(minimize)
        self._tray.activated.connect(self._tray_activated)

    def _send_to_tray(self) -> None:
        if self._tray is not None:
            self._tray.show()
            self.hide()

    def _restore_window(self) -> None:
        self.showNormal()
        self.raise_()
        self.activateWindow()
        if self._tray is not None:
            self._tray.hide()

    def _tray_activated(self, reason) -> None:
        if reason == QSystemTrayIcon.ActivationReason.Trigger:
            self._restore_window()

    def _quit_from_tray(self) -> None:
        self._restore_window()
        self.close()

    def _port(self, key: str, default: int) -> QSpinBox:
        port = QSpinBox()
        port.setRange(1, 65535)
        port.setButtonSymbols(QSpinBox.ButtonSymbols.NoButtons)
        port.setAccessibleName(f"{key.upper()} port")
        try:
            saved = int(self._settings.value(key, default))
        except (TypeError, ValueError):
            saved = default
        port.setValue(saved if 1 <= saved <= 65535 else default)
        return port

    @staticmethod
    def _metric(grid: QGridLayout, column: int, title: str) -> QLabel:
        label = _label("", "metric")
        label.setWordWrap(True)
        grid.addWidget(_label(title, "muted"), 0, column)
        grid.addWidget(label, 1, column, Qt.AlignmentFlag.AlignTop)
        return label

    @staticmethod
    def _local_addresses() -> list[str]:
        addresses = {
            address.toString() for address in QNetworkInterface.allAddresses()
            if address.protocol() == QAbstractSocket.NetworkLayerProtocol.IPv4Protocol
            and not address.isLoopback()
        }
        return sorted(addresses) or [LOOPBACK]

    def _show_binding(self, lan: bool) -> None:
        self._interface.setVisible(lan)
        self._binding.setText("Listen on a private IPv4 interface" if lan else "Listen on loopback")

    def _copy_pairing_ticket(self) -> None:
        if self._worker:
            QApplication.clipboard().setText(self._worker.receiver.identity.ticket)

    def _show_pairing_qr(self) -> None:
        if self._worker and not self._stopping and self._worker.receiver.tcp_port is not None:
            dialog = PairingDialog(self._worker.receiver, self)
            dialog.exec()
            dialog.deleteLater()

    def _snapshot(self) -> ReceiverSnapshot:
        if self._worker:
            return self._worker.receiver.snapshots.read()
        status = "vJoy · inactive" if self._backend == "vjoy" else "Mock · inactive"
        return ReceiverSnapshot(driver_status=status)

    def _probe_idle_controller(self) -> None:
        if self._worker is None and self._controller_probe is None:
            self._controller_probe = probe_vjoy()
            self._controller_setup.setToolTip(self._controller_probe.message)

    def _open_controller(self) -> None:
        dialog = ControllerDialog(
            self, self._backend, self._profile, self._snapshot,
            running=self._worker is not None, cached_probe=self._controller_probe,
        )
        accepted = dialog.exec()
        self._controller_probe = dialog.probe
        if self._controller_probe is not None:
            self._controller_setup.setToolTip(self._controller_probe.message)
        if accepted:
            self._backend = dialog.backend
            self._profile = dialog.profile
            self._profile_error = None
            self._settings.setValue("controller/backend", self._backend)
            self._settings.setValue("controller/profile", self._profile.to_json())
            self.statusBar().showMessage(f"Controller backend: {self._backend}")
            self._refresh()
        dialog.deleteLater()

    def _start_server(self) -> None:
        if self._worker is not None:
            return
        if self._allow_lan.isChecked():
            self._refresh_interfaces()
        addresses = self._local_addresses()
        lan_address = self._interface.currentData()
        try:
            if self._backend == "vjoy" and self._profile_error:
                raise ValueError(f"Review and save the vJoy profile: {self._profile_error}")
            config = ListenerConfig(
                self._tcp.value(), self._udp.value(), self._allow_lan.isChecked(),
                lan_address=lan_address,
            )
        except ValueError as error:
            self.statusBar().showMessage(str(error))
            logger.error("%s", error)
            return
        self._settings.setValue("tcp", config.tcp_port)
        self._settings.setValue("udp", config.udp_port)
        if config.allow_lan:
            self._settings.setValue("network/adapter", self._interface.currentData(Qt.ItemDataRole.UserRole + 1))
        self._ipv4.setText("Local IPv4  " + ", ".join(addresses))
        self._binding.setText(f"Listen on {config.host}")
        joystick = VJoyBackend(self._profile) if self._backend == "vjoy" else None
        try:
            self._worker = ReceiverWorker(config, joystick)
        except (OSError, ValueError) as error:
            self.statusBar().showMessage("Could not load receiver identity or trusted connection settings.")
            logger.error("Could not load receiver pairing settings: %s", error)
            return
        self._stopping = False
        self.statusBar().showMessage(f"Starting on {config.host}")
        self._worker.start()
        self._refresh()

    def _stop_server(self) -> None:
        if self._worker is not None:
            self._stopping = True
            self.statusBar().showMessage("Stopping receiver")
            self._worker.stop()
            self._refresh()

    def _refresh(self) -> None:
        worker = self._worker
        if worker is not None and not worker.alive:
            worker.join()
            self._worker = None
            self._stopping = False
            self._qr_pending = False
            self.statusBar().showMessage(
                f"Receiver error: {worker.error}" if worker.error else "Receiver stopped"
            )
            restart = self._restart_for_pairing
            self._restart_for_pairing = False
            if restart and not self._closing:
                self._start_pairing()
        self._render(self._snapshot())
        messages = self._drain_logs()
        if messages:
            self._logs.appendPlainText("\n".join(messages))
        if self._closing and self._worker is None:
            self.close()

    def _drain_logs(self) -> list[str]:
        messages = []
        for _ in range(100):
            try:
                messages.append(self._diagnostics.messages.get_nowait())
            except Empty:
                break
        return messages

    def _clear_logs(self) -> None:
        for _ in range(5):
            self._drain_logs()
        self._logs.clear()

    def _render(self, snapshot: ReceiverSnapshot) -> None:
        active = self._worker is not None
        running = snapshot.tcp_port is not None
        code = self._worker.receiver.pairing_code if self._worker and running else "—"
        state = (active, self._stopping, snapshot.tcp_port, snapshot.udp_port,
                 snapshot.device, snapshot.packet_rate, snapshot.driver_status, snapshot.controller, snapshot.output,
                 self._profile, code)
        if state == self._last_render:
            return
        self._last_render = state
        status = "Stopping" if self._stopping else (
            "Listening" if running else "Starting" if active else "Stopped"
        )
        self._service.setText(status)
        _set_flag(self._service, "running", running and not self._stopping)
        self._start.setEnabled(not active)
        self._stop.setEnabled(active and not self._stopping)
        self._copy_ticket.setEnabled(running and not self._stopping)
        lan = running and self._allow_lan.isChecked()
        can_pair = not active or (running and not self._stopping)
        self._pair_qr.setEnabled(can_pair)
        for control in (self._tcp, self._udp, self._allow_lan, self._interface, self._rescan, self._import_profile):
            control.setEnabled(not active)
        self._quick_pair.setText("Switch to LAN and show QR" if running and not lan else "Show pairing QR")
        self._pair_qr.setText(self._quick_pair.text())
        self._quick_pair.setEnabled(can_pair)
        if lan:
            pairing_hint = ("QR codes expire after two minutes." if self._worker.receiver.discovery_port else
                            "Discovery port in use. Use the QR or pairing ticket.")
            self._pair_help.setText(f"PC address  {self._interface.currentData()}:{snapshot.tcp_port} · {pairing_hint}")
        else:
            self._pair_help.setText("Show pairing QR starts the receiver on a private network adapter.")
        self._connection_help.setText("Inputs are live." if snapshot.device else (
            "Open PC connection on Android to pair." if running else "Start locally or open a private LAN session for Android."))
        self._profile_summary.setText(f"Device {self._profile.device} · {sum(bool(button) for button in self._profile.buttons)} mapped buttons")
        if running and self._qr_pending:
            self._qr_pending = False
            QTimer.singleShot(0, self._show_pairing_qr)
        if running and not self._stopping:
            self.statusBar().showMessage(f"Listening · TCP {snapshot.tcp_port} · UDP {snapshot.udp_port}")
        device = snapshot.device
        self._device.setText(f"{device.name}\n{device.address}" if device else "Disconnected")
        self._latency.setText(
            f"{device.latency_ms:.1f} ms" if device and device.latency_ms is not None else "—"
        )
        self._rate.setText(f"{snapshot.packet_rate} pkt/s")
        self._driver.setText(snapshot.driver_status)
        self._code.setText(code)
        output = snapshot.output
        if output is None:
            self._output.setText("Native vJoy output is unavailable.")
        else:
            axes = "  ·  ".join(f"{name} {value}" for name, value in output.axes)
            buttons = ", ".join(map(str, output.buttons)) or "None"
            self._output.setText(f"Native vJoy  ·  {axes}\nButtons  ·  {buttons}")
        for name, display in self._axes.items():
            display.update_value(getattr(snapshot.controller, name))
        for name, badge in self._buttons.items():
            pressed = name in snapshot.controller.buttons
            _set_flag(badge, "pressed", pressed)
            badge.setAccessibleDescription("Pressed" if pressed else "Released")

    def closeEvent(self, event: QCloseEvent) -> None:
        if self._worker is None:
            self._timer.stop()
            if self._tray is not None:
                self._tray.hide()
            event.accept()
            return
        self._closing = True
        event.ignore()
        self._stop_server()

    def shutdown(self) -> None:
        if self._worker is not None:
            self._worker.stop()
            self._worker.join()


def main() -> int:
    app = QApplication(sys.argv)
    app.setApplicationName("DriveLink Receiver")
    app.setStyle("Fusion")
    diagnostics = DiagnosticHandler()
    package_logger = logging.getLogger("drivelink_receiver")
    package_logger.setLevel(logging.INFO)
    package_logger.addHandler(diagnostics)
    window = ReceiverWindow(diagnostics, QSettings("DriveLink", "Receiver"))
    window.show()
    try:
        return app.exec()
    finally:
        window.shutdown()
        package_logger.removeHandler(diagnostics)


if __name__ == "__main__":
    raise SystemExit(main())
