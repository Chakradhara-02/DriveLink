from abc import ABC, abstractmethod

from .controller_state import NEUTRAL, ControllerOutput, ControllerState
from .joystick_profile import JoystickProfile


class BackendError(RuntimeError):
    """An actionable virtual-controller configuration or driver failure."""


class ControllerBackend(ABC):
    @property
    @abstractmethod
    def status(self) -> str: ...

    @property
    def output(self) -> ControllerOutput | None:
        return None

    @abstractmethod
    def start(self) -> None: ...
    @abstractmethod
    def apply(self, state: ControllerState) -> None: ...
    @abstractmethod
    def gear(self, action: str) -> bool: ...
    @abstractmethod
    def reset(self) -> None: ...
    @abstractmethod
    def close(self) -> None: ...

    def tick(self) -> None:
        """Advance time-sensitive output even between input packets."""

    def configure_layout(self, mapping: object) -> None:
        if mapping is not None:
            raise ValueError("This controller backend cannot remap a mobile layout.")
        self.reset()


class MockJoystick(ControllerBackend):
    def __init__(self) -> None:
        self.state = NEUTRAL
        self._active = False
        self.last_gear: str | None = None

    @property
    def status(self) -> str:
        return "Mock · ready" if self._active else "Mock · inactive"

    def start(self) -> None:
        self.reset()
        self._active = True

    def apply(self, state: ControllerState) -> None:
        if not self._active:
            raise RuntimeError("Virtual joystick backend is inactive")
        self.state = state

    def reset(self) -> None:
        self.state = NEUTRAL
        self.last_gear = None

    def gear(self, action: str) -> bool:
        if not self._active:
            raise RuntimeError("Virtual joystick backend is inactive")
        self.last_gear = action
        return True

    def close(self) -> None:
        self.reset()
        self._active = False

    def configure_layout(self, mapping: object) -> None:
        if mapping is not None:
            JoystickProfile().with_layout(mapping)
        self.reset()
