import json
import math
from dataclasses import dataclass, replace
from pathlib import Path

from .automatic_controls import AUTOMATIC_BUTTONS, PAN_BUTTONS
from .controller_state import BUTTONS

AXIS_INPUTS = ("steering", "accelerator", "brake", "clutch")
AXIS_FIELDS = {
    "X": (0x30, "wAxisX"), "Y": (0x31, "wAxisY"), "Z": (0x32, "wAxisZ"),
    "Rx": (0x33, "wAxisXRot"), "Ry": (0x34, "wAxisYRot"), "Rz": (0x35, "wAxisZRot"),
    "Slider": (0x36, "wSlider"), "Dial": (0x37, "wDial"),
    "Wheel": (0x38, "wWheel"), "Accelerator": (0xC4, "wAccelerator"),
    "Brake": (0xC5, "wBrake"), "Clutch": (0xC6, "wClutch"),
    "Steering": (0xC8, "wSteering"), "Aileron": (0xB0, "wAileron"),
    "Rudder": (0xBA, "wRudder"), "Throttle": (0xBB, "wThrottle"),
}


@dataclass(frozen=True, slots=True)
class AxisBinding:
    axis: str | None
    inverted: bool = False
    safe: float = 0


@dataclass(frozen=True, slots=True)
class JoystickProfile:
    device: int = 1
    axes: tuple[AxisBinding, ...] = tuple(AxisBinding(axis) for axis in ("X", "Y", "Z", "Rz"))
    buttons: tuple[int, ...] = tuple(range(1, len(BUTTONS) + 1))
    automatic: bool = False
    camera_pan: bool = False

    @property
    def button_names(self) -> tuple[str, ...]:
        if not self.automatic:
            return BUTTONS
        return (*AUTOMATIC_BUTTONS, *PAN_BUTTONS) if self.camera_pan else AUTOMATIC_BUTTONS

    def __post_init__(self) -> None:
        if type(self.device) is not int or not 1 <= self.device <= 16:
            raise ValueError("vJoy device ID must be 1–16.")
        if len(self.axes) != len(AXIS_INPUTS) or len(self.buttons) != len(self.button_names):
            raise ValueError("The profile must define every axis and button mapping.")
        used_axes = set()
        for name, binding in zip(AXIS_INPUTS, self.axes, strict=True):
            if binding.axis is not None:
                if binding.axis not in AXIS_FIELDS or binding.axis in used_axes:
                    raise ValueError(f"{name.capitalize()} needs a supported, unique vJoy axis.")
                used_axes.add(binding.axis)
            minimum = -1 if name == "steering" else 0
            if (
                type(binding.inverted) is not bool
                or type(binding.safe) not in (int, float)
                or not minimum <= binding.safe <= 1
            ):
                raise ValueError(f"{name.capitalize()} safe position must be {minimum} to 1.")
        if any(type(button) is not int or not 0 <= button <= 128 for button in self.buttons):
            raise ValueError("Button mappings must be 0 (off) or 1–128.")
        mapped = [button for button in self.buttons if button]
        if len(mapped) != len(set(mapped)):
            raise ValueError("Each active input must use a different vJoy button.")

    @classmethod
    def from_json(cls, text: str) -> "JoystickProfile":
        defaults = cls()
        try:
            data = json.loads(text)
            axes = data.get("axes", {})
            buttons = data.get("buttons", {})
            if set(data) - {"device", "axes", "buttons"} or set(axes) - set(AXIS_INPUTS) or set(buttons) - set(BUTTONS):
                raise ValueError("Unknown field in vJoy profile.")
            return cls(
                data.get("device", defaults.device),
                tuple(AxisBinding(**axes[name]) if name in axes else item
                      for name, item in zip(AXIS_INPUTS, defaults.axes, strict=True)),
                tuple(buttons.get(name, item) for name, item in zip(BUTTONS, defaults.buttons, strict=True)),
            )
        except (TypeError, AttributeError, json.JSONDecodeError) as error:
            raise ValueError("Invalid vJoy profile JSON.") from error

    @classmethod
    def load(cls, path: Path) -> "JoystickProfile":
        return cls.from_json(path.read_text(encoding="utf-8-sig"))

    def to_json(self) -> str:
        return json.dumps({
            "device": self.device,
            "axes": {name: {"axis": binding.axis, "inverted": binding.inverted, "safe": binding.safe}
                     for name, binding in zip(AXIS_INPUTS, self.axes, strict=True)},
            "buttons": dict(zip(self.button_names, self.buttons, strict=True)),
        }, indent=2)

    def with_layout(self, mapping: object) -> "JoystickProfile":
        """Keep the PC-selected device and axis safety settings."""
        if not isinstance(mapping, dict) or set(mapping) not in ({"axes", "buttons"}, {"axes", "buttons", "automatic"}):
            raise ValueError("Expected complete axis and button maps.")
        automatic = mapping.get("automatic", False)
        if type(automatic) is not bool:
            raise ValueError("Invalid automatic cockpit flag.")
        names = AUTOMATIC_BUTTONS if automatic else BUTTONS
        axes, buttons = mapping["axes"], mapping["buttons"]
        camera_pan = (automatic and isinstance(buttons, dict)
                      and set(buttons) == set((*AUTOMATIC_BUTTONS, *PAN_BUTTONS)))
        if camera_pan:
            names = (*names, *PAN_BUTTONS)
        if (not isinstance(axes, dict) or set(axes) != set(AXIS_INPUTS)
                or not isinstance(buttons, dict) or set(buttons) != set(names)
                or any(axis is not None and not isinstance(axis, str) for axis in axes.values())):
            raise ValueError("Invalid layout assignment fields.")
        if automatic and (axes["clutch"] is not None or any(axes[name] is None for name in AXIS_INPUTS[:3])
                          or any(not value for value in buttons.values())):
            raise ValueError("Automatic driving needs steering, accelerator, brake, and all its buttons.")
        return replace(self, automatic=automatic, camera_pan=camera_pan,
                       axes=tuple(replace(binding, axis=axes[name])
                                  for name, binding in zip(AXIS_INPUTS, self.axes, strict=True)),
                       buttons=tuple(buttons[name] for name in names))


@dataclass(frozen=True, slots=True)
class AxisRange:
    minimum: int
    maximum: int

    def __post_init__(self) -> None:
        if self.minimum >= self.maximum:
            raise ValueError("Invalid vJoy axis bounds.")

    def map(self, value: float, *, signed: bool, inverted: bool, safe: float) -> int:
        if not math.isfinite(value):
            value = safe
        if signed:
            value = (min(1, max(-1, value)) + 1) / 2
        else:
            value = min(1, max(0, value))
        fraction = 1 - value if inverted else value
        return round(self.minimum + (self.maximum - self.minimum) * fraction)
