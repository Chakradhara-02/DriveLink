from math import ceil

import qrcode
from PySide6.QtCore import Qt, QTimer
from PySide6.QtGui import QPainter, QPixmap
from PySide6.QtWidgets import QDialog, QLabel, QPushButton, QVBoxLayout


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
        self._showing_code = False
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
            self._showing_code = True
        except ValueError as error:
            self._image.clear()
            self._showing_code = False
            self._status.setText(str(error))
        else:
            self._refresh()

    def _refresh(self):
        if not self._showing_code:
            return
        remaining = self._receiver.pairing.offer_seconds_remaining()
        if remaining:
            self._status.setText(f"Single use · expires in {ceil(remaining)} s")
            return
        self._showing_code = False
        self._image.clear()
        self._status.setText(
            "Code used or no longer available. Generate a new code to pair."
            if remaining is None else "Code expired. Generate a new code to pair."
        )
