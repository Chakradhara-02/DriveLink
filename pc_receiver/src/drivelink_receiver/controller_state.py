from dataclasses import dataclass
from threading import Lock

BUTTONS = (
    "gear_down", "gear_up", "horn", "left_indicator", "right_indicator",
    "headlights", "parking_brake", "cruise_control", "camera",
)


@dataclass(frozen=True, slots=True)
class ControllerState:
    steering: float = 0.0
    accelerator: float = 0.0
    brake: float = 0.0
    clutch: float = 0.0
    buttons: frozenset[str] = frozenset()


NEUTRAL = ControllerState()


@dataclass(frozen=True, slots=True)
class DeviceInfo:
    name: str
    address: str
    latency_ms: float | None = None


@dataclass(frozen=True, slots=True)
class ControllerOutput:
    device: int
    axes: tuple[tuple[str, int], ...]
    buttons: tuple[int, ...]


@dataclass(frozen=True, slots=True)
class ReceiverSnapshot:
    tcp_port: int | None = None
    udp_port: int | None = None
    device: DeviceInfo | None = None
    packet_rate: int = 0
    controller: ControllerState = NEUTRAL
    driver_status: str = "Mock · inactive"
    output: ControllerOutput | None = None


class SnapshotStore:
    """Exchange immutable snapshots between the network and UI threads."""

    def __init__(self) -> None:
        self._lock = Lock()
        self._latest = ReceiverSnapshot()

    def publish(self, snapshot: ReceiverSnapshot) -> None:
        with self._lock:
            self._latest = snapshot

    def read(self) -> ReceiverSnapshot:
        with self._lock:
            return self._latest
