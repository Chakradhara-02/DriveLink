import sys
from pathlib import Path
from tempfile import TemporaryDirectory

from PySide6.QtCore import QSettings
from PySide6.QtWidgets import QApplication

from drivelink_receiver.desktop import DiagnosticHandler, ReceiverWindow, main
from drivelink_receiver.pairing_dialog import qr_pixmap
from drivelink_receiver.vjoy import probe_vjoy


def smoke_check() -> int:
    app = QApplication(["DriveLink Receiver", "-platform", "offscreen"])
    app.setStyle("Fusion")
    with TemporaryDirectory() as directory:
        settings = QSettings(str(Path(directory) / "smoke.ini"), QSettings.Format.IniFormat)
        window = ReceiverWindow(DiagnosticHandler(), settings)
        window.show()
        for index in range(6):
            window._navigation.button(index).click()
            app.processEvents()
            if window._pages.currentIndex() != index:
                raise RuntimeError("Receiver navigation failed to initialize")
        if qr_pixmap("https://github.com/Chakradhara-02/DriveLink").isNull():
            raise RuntimeError("Receiver QR rendering failed to initialize")
        probe_vjoy()
        window.close()
    return 0


if __name__ == "__main__":
    raise SystemExit(smoke_check() if sys.argv[1:] == ["--smoke-check"] else main())
