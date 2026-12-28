from math import ceil
from time import monotonic

import qrcode
from PySide6.QtCore import Qt, QTimer
from PySide6.QtGui import QPainter, QPixmap
from PySide6.QtWidgets import QDialog, QLabel, QPushButton, QVBoxLayout

from .pairing import QR_LIFETIME


def qr_pixmap(payload: str) -> QPixmap:
    code = qrcode.QRCode(border=4)
    code.add_data(payload)
    matrix = code.get_matrix()
    scale = 6
    pixmap = QPixmap(len(matrix) * scale, len(matrix) * scale)
    pixmap.fill(Qt.GlobalColor.white)
    painter = QPainter(pixmap)
    try:
        for y, row in enumerate(matrix):
            for x, module in enumerate(row):
                if module:
                    painter.fillRect(x * scale, y * scale, scale, scale, Qt.GlobalColor.black)
    finally:
        painter.end()
    return pixmap


class PairingDialog(QDialog):
    def __init__(self, receiver, parent=None):
        super().__init__(parent)
        self._receiver = receiver
        self._expires = 0.0
        self.setWindowTitle("Pair DriveLink Android")
        layout = QVBoxLayout(self)
        layout.addWidget(QLabel("On your phone, open PC connection and select Scan pairing QR."))
        self._image = QLabel(alignment=Qt.AlignmentFlag.AlignCenter)
        self._image.setAccessibleName("DriveLink pairing QR code")
        layout.addWidget(self._image)
        self._status = QLabel()
        layout.addWidget(self._status)
        renew = QPushButton("Generate new code")
        renew.clicked.connect(self._generate)
        layout.addWidget(renew)
        timer = QTimer(self)
        timer.timeout.connect(self._refresh)
        timer.start(500)
        self._generate()

    def _generate(self):
        try:
            self._image.setPixmap(qr_pixmap(self._receiver.pairing_qr()))
            self._expires = monotonic() + QR_LIFETIME
        except ValueError as error:
            self._image.clear()
            self._expires = 0
            self._status.setText(str(error))
        else:
            self._refresh()

    def _refresh(self):
        if not self._expires:
            return
        remaining = max(0, ceil(self._expires - monotonic()))
        if remaining:
            self._status.setText(f"Single use · expires in {remaining} s")
        else:
            self._image.clear()
            self._status.setText("Code expired. Generate a new code to pair.")
