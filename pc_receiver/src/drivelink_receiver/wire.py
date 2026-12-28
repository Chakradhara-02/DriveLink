import hmac
import json
import struct
from dataclasses import dataclass

from .controller_state import BUTTONS, ControllerState

VERSION = 2
MAX_MESSAGE = 1024
MAX_SEQUENCE = 2**63 - 1
HEADER = struct.Struct("!4sBB16sQQffffI")
PACKET_SIZE = HEADER.size + 32
STATE_BUTTONS = BUTTONS[2:]
_BUTTON_SETS = tuple(frozenset(button for index, button in enumerate(STATE_BUTTONS) if mask & (1 << index))
                     for mask in range(1 << len(STATE_BUTTONS)))
MIN_RATE, MAX_RATE, DEFAULT_RATE = 10, 120, 60


def encode(message: dict) -> bytes:
    return json.dumps(message, separators=(",", ":")).encode("utf-8") + b"\n"


def decode(data: bytes) -> dict:
    if len(data) > MAX_MESSAGE:
        raise ValueError("Message too large")
    try:
        message = json.loads(data.decode("utf-8"))
    except (ValueError, RecursionError) as error:
        raise ValueError("Invalid JSON message") from error
    if not isinstance(message, dict):
        raise ValueError("Expected a JSON object")
    return message


def device_name(message: dict) -> str:
    name = message.get("name")
    if (
        message.get("type") != "hello"
        or type(message.get("version")) is not int
        or message["version"] != VERSION
        or not isinstance(name, str)
        or not 1 <= len(name.strip()) <= 48
        or not name.isprintable()
    ):
        raise ValueError("Invalid hello")
    return name.strip()


@dataclass(frozen=True, slots=True)
class InputFrame:
    sequence: int
    timestamp_ms: int
    controller: ControllerState


def input_frame(data: bytes, session: bytes, key: bytes) -> InputFrame:
    if len(data) != PACKET_SIZE:
        raise ValueError("Invalid input length")
    magic, version, flags, identifier, seq, timestamp, steer, gas, brake, clutch, bits = HEADER.unpack_from(data)
    if (magic, version, flags, identifier) != (b"DLNK", VERSION, 0, session):
        raise ValueError("Invalid input header")
    view = memoryview(data)
    if not hmac.compare_digest(view[HEADER.size:], hmac.digest(key, view[:HEADER.size], "sha256")):
        raise ValueError("Invalid input authentication")
    if (
        seq > MAX_SEQUENCE or timestamp > MAX_SEQUENCE or bits >> len(STATE_BUTTONS)
        or not (-1 <= steer <= 1 and 0 <= gas <= 1 and 0 <= brake <= 1 and 0 <= clutch <= 1)
    ):
        raise ValueError("Invalid controller state")
    return InputFrame(seq, timestamp, ControllerState(steer, gas, brake, clutch, _BUTTON_SETS[bits]))


def encode_input(session: bytes, key: bytes, sequence: int, timestamp: int, state: ControllerState) -> bytes:
    bits = sum(1 << index for index, button in enumerate(STATE_BUTTONS) if button in state.buttons)
    body = HEADER.pack(
        b"DLNK", VERSION, 0, session, sequence, timestamp,
        state.steering, state.accelerator, state.brake, state.clutch, bits,
    )
    return body + hmac.digest(key, body, "sha256")


def rate(value: object) -> int:
    if type(value) is not int or not MIN_RATE <= value <= MAX_RATE:
        raise ValueError("Unsupported transmission rate")
    return value
