"""Local pairing offers and trusted-device credentials."""

import os
import re
import secrets
from pathlib import Path
from tempfile import NamedTemporaryFile
from threading import Lock
from time import monotonic, time
from urllib.parse import urlencode

from cryptography.fernet import Fernet, InvalidToken

QR_LIFETIME = 120
TRUST_LIFETIME = 90 * 24 * 60 * 60
TRUST_PURPOSE = b"DriveLink trusted connection v1"
QR_TOKEN = re.compile(r"[0-9a-f]{64}")
TRUST_TOKEN = re.compile(r"[A-Za-z0-9_-]{80,254}={0,2}")


def settings_directory() -> Path:
    if configured := os.environ.get("DRIVELINK_STATE_DIR"):
        return Path(configured)
    return Path(os.environ.get("LOCALAPPDATA", Path.home() / ".local" / "share")) / "DriveLink"


def load_or_create(path: Path, generate) -> bytes:
    try:
        return path.read_bytes()
    except FileNotFoundError:
        path.parent.mkdir(parents=True, exist_ok=True, mode=0o700)
    output = NamedTemporaryFile(dir=path.parent, delete=False)
    temporary = Path(output.name)
    try:
        with output:
            output.write(generate())
        try:
            os.link(temporary, path)
        except FileExistsError:
            pass
        return path.read_bytes()
    finally:
        temporary.unlink(missing_ok=True)


class PairingAuthority:
    def __init__(self, directory: Path | None = None, clock=monotonic, wall_clock=time):
        key = Fernet.generate_key() if directory is None else load_or_create(
            directory / "trusted.key", Fernet.generate_key,
        )
        self._trusted = Fernet(key)
        self._clock = clock
        self._wall_clock = wall_clock
        self._lock = Lock()
        self._offer: str | None = None
        self._expires = 0.0

    def issue(self, host: str, port: int, fingerprint: str) -> str:
        with self._lock:
            self._offer = secrets.token_hex(32)
            self._expires = self._clock() + QR_LIFETIME
            query = urlencode({"host": host, "port": port, "pin": fingerprint, "token": self._offer})
            return f"drivelink://pair/v1?{query}"

    def revoke_offer(self) -> None:
        with self._lock:
            self._offer = None

    def offer_seconds_remaining(self) -> float | None:
        with self._lock:
            return None if self._offer is None else max(0, self._expires - self._clock())

    def use_offer(self, token, *, consume: bool) -> bool:
        with self._lock:
            valid = (isinstance(token, str) and QR_TOKEN.fullmatch(token) is not None
                     and self._offer is not None and self._clock() < self._expires
                     and secrets.compare_digest(token, self._offer))
            if valid and consume:
                self._offer = None
            return valid

    def trust(self) -> str:
        return self._trusted.encrypt_at_time(TRUST_PURPOSE, int(self._wall_clock())).decode("ascii")

    def accepts(self, token) -> bool:
        if not isinstance(token, str) or TRUST_TOKEN.fullmatch(token) is None:
            return False
        try:
            return self._trusted.decrypt_at_time(
                token.encode("ascii"), TRUST_LIFETIME, int(self._wall_clock()),
            ) == TRUST_PURPOSE
        except InvalidToken:
            return False
