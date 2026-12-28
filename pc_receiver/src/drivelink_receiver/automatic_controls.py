"""Reliable automatic-cockpit controls, independent of joystick drivers."""

from collections import deque
from dataclasses import dataclass

RANGES = ("range_drive", "range_neutral", "range_reverse")
PULSE_BUTTONS = (
    "left_indicator", "right_indicator", "headlights", "parking_brake", "cruise_control",
    "camera", "high_beams", "hazards", "wipers", "engine",
)
AUTOMATIC_BUTTONS = (*RANGES, "horn", *PULSE_BUTTONS)
PAN_BUTTONS = ("camera_left", "camera_right")
PULSE_SECONDS = .10
GAP_SECONDS = .05
MAX_PENDING = 4


@dataclass(slots=True)
class _Pulse:
    down: bool
    deadline: float
    pending: int = 0


@dataclass(slots=True)
class _HornPress:
    released: bool = False


class AutomaticControls:
    def __init__(self, *, camera_pan=False):
        self._camera_pan = camera_pan
        self._pan: str | None = None
        self._pulses: dict[str, _Pulse] = {}
        self._range: str | None = None
        self._horn_queue: deque[_HornPress] = deque()
        self._horn_touch: _HornPress | None = None
        self._horn_active: _HornPress | None = None
        self._horn_deadline = 0.0
        self.buttons: frozenset[str] = frozenset()

    def reset(self):
        self._pulses.clear()
        self._range = None
        self._pan = None
        self._clear_horn()
        self.buttons = frozenset()

    def _clear_horn(self):
        self._horn_queue.clear()
        self._horn_touch = self._horn_active = None
        self._horn_deadline = 0.0

    def command(self, action, target, now: float) -> bool:
        if action == "select" and target in RANGES:
            self._range = target
        elif action == "pan" and self._camera_pan and target in (*PAN_BUTTONS, "center"):
            self._pan = None if target == "center" else target
        elif action == "pulse" and target in PULSE_BUTTONS:
            pulse = self._pulses.get(target)
            if pulse is None:
                self._pulses[target] = _Pulse(True, now + PULSE_SECONDS)
            elif pulse.pending < MAX_PENDING:
                pulse.pending += 1
            else:
                return False
        elif target == "horn" and action == "press":
            if self._horn_touch is None:
                if len(self._horn_queue) >= MAX_PENDING:
                    return False
                self._horn_touch = _HornPress()
                self._horn_queue.append(self._horn_touch)
        elif target == "horn" and action == "release":
            if self._horn_touch is not None:
                self._horn_touch.released = True
                self._horn_touch = None
        elif target == "horn" and action == "cancel":
            self._clear_horn()
        else:
            return False
        self.tick(now, changed=True)
        return True

    def tick(self, now: float, *, changed=False) -> bool:
        if not changed and not (self._pulses or self._horn_active or self._horn_queue):
            return False
        if now >= self._horn_deadline:
            if self._horn_active is not None and self._horn_active.released:
                self._horn_active = None
                self._horn_deadline = now + GAP_SECONDS
            elif self._horn_active is None and self._horn_queue:
                self._horn_active = self._horn_queue.popleft()
                self._horn_deadline = now + PULSE_SECONDS
        for name, pulse in tuple(self._pulses.items()):
            if now < pulse.deadline:
                continue
            if pulse.down:
                pulse.down, pulse.deadline = False, now + GAP_SECONDS
            elif pulse.pending:
                pulse.pending -= 1
                pulse.down, pulse.deadline = True, now + PULSE_SECONDS
            else:
                del self._pulses[name]
        buttons = {name for name, pulse in self._pulses.items() if pulse.down}
        if self._range is not None:
            buttons.add(self._range)
        if self._pan is not None:
            buttons.add(self._pan)
        if self._horn_active is not None:
            buttons.add("horn")
        if buttons == self.buttons:
            return False
        self.buttons = frozenset(buttons)
        return True
