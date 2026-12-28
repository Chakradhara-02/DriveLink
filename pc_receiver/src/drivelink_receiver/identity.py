import hashlib
import secrets
import ssl
from dataclasses import dataclass
from datetime import UTC, datetime, timedelta
from pathlib import Path
from tempfile import TemporaryDirectory

from cryptography import x509
from cryptography.hazmat.primitives import hashes, serialization
from cryptography.hazmat.primitives.asymmetric import ec
from cryptography.x509.oid import NameOID

from .pairing import load_or_create


@dataclass(frozen=True, slots=True)
class Identity:
    context: ssl.SSLContext
    fingerprint: str
    code: str

    @property
    def ticket(self) -> str:
        return f"{self.fingerprint}:{self.code}"


def _generate_identity() -> bytes:
    key = ec.generate_private_key(ec.SECP256R1())
    name = x509.Name([x509.NameAttribute(NameOID.COMMON_NAME, "DriveLink Receiver")])
    now = datetime.now(UTC)
    certificate = (
        x509.CertificateBuilder().subject_name(name).issuer_name(name)
        .public_key(key.public_key()).serial_number(x509.random_serial_number())
        .not_valid_before(now - timedelta(minutes=5))
        .not_valid_after(now + timedelta(days=3650))
        .sign(key, hashes.SHA256())
    )
    return certificate.public_bytes(serialization.Encoding.PEM) + key.private_bytes(
        serialization.Encoding.PEM, serialization.PrivateFormat.PKCS8,
        serialization.NoEncryption(),
    )


def create_identity(directory: Path | None = None) -> Identity:
    content = (_generate_identity() if directory is None else
               load_or_create(directory / "receiver.pem", _generate_identity))
    certificate = x509.load_pem_x509_certificate(content)
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_SERVER)
    context.minimum_version = ssl.TLSVersion.TLSv1_3
    with TemporaryDirectory(prefix="drivelink-tls-") as folder:
        pem = Path(folder) / "identity.pem"
        pem.write_bytes(content)
        context.load_cert_chain(pem)
    fingerprint = hashlib.sha256(certificate.public_bytes(serialization.Encoding.DER)).hexdigest()
    return Identity(context, fingerprint, f"{secrets.randbelow(100_000_000):08d}")
