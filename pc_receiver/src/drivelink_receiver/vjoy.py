import ctypes
import logging
import os
import platform
import sys
from collections import deque
from collections.abc import Callable
from dataclasses import dataclass
from enum import IntEnum
from pathlib import Path
from time import monotonic

from .controller_state import NEUTRAL, ControllerOutput, ControllerState
from .joystick_profile import AXIS_FIELDS, AXIS_INPUTS, AxisRange, JoystickProfile
from .virtual_joystick import BackendError, ControllerBackend

logger = logging.getLogger(__name__)
DLL_NAME = "vJoyInterface.dll"
SDK_VERSION = 0x0222


class DeviceStatus(IntEnum):
    OWNED = 0
    FREE = 1
    BUSY = 2
    MISSING = 3
    UNKNOWN = 4


@dataclass(frozen=True, slots=True)
class Device:
    id: int
    status: DeviceStatus
    axes: tuple[tuple[str, AxisRange], ...]
    buttons: int


@dataclass(frozen=True, slots=True)
class DriverProbe:
    message: str
    path: Path | None = None
    sdk_version: int | None = None
    driver_version: int | None = None
    devices: tuple[Device, ...] = ()
    compatible: bool = False


class PositionV3(ctypes.Structure):
    """JOYSTICK_POSITION selected by USE_JOYSTICK_API_VERSION in SDK 2.2.2.0."""

    _fields_ = [
        ("bDevice", ctypes.c_uint8),
        *((name, ctypes.c_int32) for name in (
            "wThrottle", "wRudder", "wAileron", "wAxisX", "wAxisY", "wAxisZ",
            "wAxisXRot", "wAxisYRot", "wAxisZRot", "wSlider", "wDial", "wWheel",
            "wAccelerator", "wBrake", "wClutch", "wSteering", "wAxisVX", "wAxisVY",
        )),
        *((name, ctypes.c_uint32) for name in (
            "lButtons", "bHats", "bHatsEx1", "bHatsEx2", "bHatsEx3",
            "lButtonsEx1", "lButtonsEx2", "lButtonsEx3",
        )),
        *((name, ctypes.c_int32) for name in ("wAxisVZ", "wAxisVBRX", "wAxisVBRY", "wAxisVBRZ")),
    ]


def _registry_locations():
    import winreg

    key_name = r"SOFTWARE\Microsoft\Windows\CurrentVersion\Uninstall"
    for view in (winreg.KEY_WOW64_64KEY, winreg.KEY_WOW64_32KEY):
        try:
            root = winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, key_name, 0, winreg.KEY_READ | view)
        except OSError:
            continue
        with root:
            for index in range(winreg.QueryInfoKey(root)[0]):
                try:
                    with winreg.OpenKey(root, winreg.EnumKey(root, index)) as item:
                        name, _ = winreg.QueryValueEx(item, "DisplayName")
                        if not str(name).casefold().startswith("vjoy"):
                            continue
                        for field in ("DllX64Location", "InstallLocation"):
                            try:
                                value, _ = winreg.QueryValueEx(item, field)
                            except OSError:
                                continue
                            if isinstance(value, str) and value:
                                yield Path(os.path.expandvars(value))
                except OSError:
                    continue


def _driver_paths() -> tuple[Path, ...]:
    locations = list(_registry_locations())
    for variable in ("ProgramW6432", "ProgramFiles", "ProgramFiles(x86)"):
        if root := os.environ.get(variable):
            locations.append(Path(root) / "vJoy")
    return tuple(dict.fromkeys(
        candidate for root in locations if root.is_absolute()
        for candidate in (root / "x64" / DLL_NAME, root / DLL_NAME)
    ))


def _driver_registered() -> bool:
    import winreg

    try:
        with winreg.OpenKey(winreg.HKEY_LOCAL_MACHINE, r"SYSTEM\CurrentControlSet\Services\vjoy"):
            return True
    except OSError:
        return False


class VJoySdk:
    """Narrow adapter around the vendor's cdecl feeder API."""

    def __init__(self, path: Path) -> None:
        # Absolute path and restricted search flags avoid searching the working directory.
        self._dll = ctypes.CDLL(str(path), winmode=0x1100)
        boolean, uint, word = ctypes.c_int32, ctypes.c_uint32, ctypes.c_uint16
        long_ptr = ctypes.POINTER(ctypes.c_int32)
        self.enabled = self._bind("vJoyEnabled", boolean)
        self.driver_match = self._bind("DriverMatch", boolean, ctypes.POINTER(word), ctypes.POINTER(word))
        self._status = self._bind("GetVJDStatus", ctypes.c_int32, uint)
        self._axis_exists = self._bind("GetVJDAxisExist", boolean, uint, uint)
        self._axis_min = self._bind("GetVJDAxisMin", boolean, uint, uint, long_ptr)
        self._axis_max = self._bind("GetVJDAxisMax", boolean, uint, uint, long_ptr)
        self._buttons = self._bind("GetVJDButtonNumber", ctypes.c_int32, uint)
        self.acquire = self._bind("AcquireVJD", boolean, uint)
        self.release = self._bind("RelinquishVJD", None, uint)
        self._update = self._bind("UpdateVJD", boolean, uint, ctypes.POINTER(PositionV3))

    def _bind(self, name, result, *arguments):
        function = getattr(self._dll, name)
        function.restype = result
        function.argtypes = arguments
        return function

    def versions(self) -> tuple[bool, int, int]:
        sdk, driver = ctypes.c_uint16(), ctypes.c_uint16()
        matched = self.driver_match(ctypes.byref(sdk), ctypes.byref(driver))
        return bool(matched), sdk.value, driver.value

    def status(self, device: int) -> DeviceStatus:
        try:
            return DeviceStatus(self._status(device))
        except ValueError:
            return DeviceStatus.UNKNOWN

    def describe(self, device: int) -> Device:
        axes = []
        for name, (usage, _) in AXIS_FIELDS.items():
            if not self._axis_exists(device, usage):
                continue
            low, high = ctypes.c_int32(), ctypes.c_int32()
            if (self._axis_min(device, usage, ctypes.byref(low))
                and self._axis_max(device, usage, ctypes.byref(high))
                and low.value < high.value):
                axes.append((name, AxisRange(low.value, high.value)))
        return Device(device, self.status(device), tuple(axes), max(0, min(128, self._buttons(device))))

    def write(self, device: int, report: PositionV3) -> bool:
        return bool(self._update(device, ctypes.byref(report)))


def _load_sdk() -> tuple[VJoySdk | None, DriverProbe]:
    if sys.platform != "win32" or ctypes.sizeof(ctypes.c_void_p) != 8 or platform.machine().lower() not in ("amd64", "x86_64"):
        return None, DriverProbe("vJoy requires 64-bit Windows on x64 and 64-bit Python.")
    if sys.getwindowsversion().major < 10:
        return None, DriverProbe("This vJoy backend targets Windows 10 and 11.")
    rejected = None
    for path in _driver_paths():
        if not path.is_file():
            continue
        try:
            sdk = VJoySdk(path)
            matched, sdk_version, driver_version = sdk.versions()
            if not sdk.enabled():
                reason = "vJoy DLL found, but the driver reports disabled or unavailable."
            elif not matched or (sdk_version, driver_version) != (SDK_VERSION, SDK_VERSION):
                reason = "Unsupported vJoy driver/SDK pair. Use the matching signed BrunnerInnovation vJoy 2.2.2.0 release."
            else:
                devices = tuple(sdk.describe(index) for index in range(1, 17)
                                if sdk.status(index) in (DeviceStatus.OWNED, DeviceStatus.FREE, DeviceStatus.BUSY))
                return sdk, DriverProbe(
                    "vJoy driver and SDK match." if devices else "vJoy is enabled. Configure a device in vJoy.",
                    path, sdk_version, driver_version, devices, compatible=True,
                )
            rejected = DriverProbe(reason, path, sdk_version, driver_version)
        except (OSError, AttributeError) as error:
            rejected = DriverProbe(f"Could not load the installed vJoy SDK: {error}", path)
    if rejected is not None:
        return None, rejected
    message = (
        "vJoy driver registration found, but the x64 SDK DLL is missing."
        if _driver_registered()
        else "vJoy installation not detected. Install the signed x64 vJoy driver and SDK."
    )
    return None, DriverProbe(message)


def probe_vjoy() -> DriverProbe:
    """Inspect the installed driver and device capabilities without acquiring a device."""
    return _load_sdk()[1]


class VJoyBackend(ControllerBackend):
    def __init__(
        self, profile: JoystickProfile,
        *, loader: Callable[[], tuple[VJoySdk | None, DriverProbe]] = _load_sdk,
        clock: Callable[[], float] = monotonic,
    ) -> None:
        self.profile = profile
        self._desktop_profile = profile
        self._loader = loader
        self._clock = clock
        self._sdk: VJoySdk | None = None
        self._axes: dict[str, AxisRange] = {}
        self._centered: dict[str, int] = {}
        self._button_count = 0
        self._buttons = dict(zip(profile.button_names, profile.buttons, strict=True))
        self._state = NEUTRAL
        self._last_write_safe = True
        self._output: ControllerOutput | None = None
        self._fault: str | None = None
        self._gear_queue: deque[int] = deque()
        self._gear_button = 0
        self._gear_deadline: float | None = None
        self._next_ownership_check = 0.0

    @property
    def status(self) -> str:
        if self._fault:
            return f"vJoy · {self._fault}"
        return f"vJoy · device {self.profile.device}" if self._sdk else "vJoy · inactive"

    @property
    def output(self) -> ControllerOutput | None:
        return self._output

    def start(self) -> None:
        if self._sdk is not None:
            raise BackendError("The vJoy device is already acquired.")
        self._fault = None
        sdk, probe = self._loader()
        device = self.profile.device
        if sdk is None:
            self._fault = "unavailable"
            raise BackendError(probe.message)
        status = sdk.status(device)
        if status is not DeviceStatus.FREE or not sdk.acquire(device):
            self._fault = "acquisition failed"
            raise BackendError(f"Could not acquire vJoy device {device} ({sdk.status(device).name.lower()}).")
        self._sdk = sdk
        self._next_ownership_check = self._clock() + 1
        try:
            info = sdk.describe(device)
            if info.status is not DeviceStatus.OWNED:
                raise BackendError(f"vJoy device {device} lost ownership during setup.")
            self._axes = dict(info.axes)
            self._centered = {axis: bounds.map(0, signed=True, inverted=False, safe=0)
                              for axis, bounds in self._axes.items()}
            self._button_count = info.buttons
            try:
                self._validate_capabilities(self.profile)
            except ValueError as error:
                raise BackendError(str(error)) from error
            self.reset()
        except Exception:
            self._fault = self._fault or "configuration failed"
            self._release()
            raise

    def _validate_capabilities(self, profile: JoystickProfile) -> None:
        for name, binding in zip(AXIS_INPUTS, profile.axes, strict=True):
            if binding.axis is not None and binding.axis not in self._axes:
                raise ValueError(f"vJoy device {profile.device} has no {binding.axis} axis for {name}.")
        for name, button in zip(profile.button_names, profile.buttons, strict=True):
            if button > self._button_count:
                raise ValueError(f"{name} uses button {button}, but vJoy exposes {self._button_count} buttons.")

    def configure_layout(self, mapping: object) -> None:
        profile = self._desktop_profile if mapping is None else self._desktop_profile.with_layout(mapping)
        self._validate_capabilities(profile)
        self.reset()
        if profile != self.profile:
            self.profile = profile
            self._buttons = dict(zip(profile.button_names, profile.buttons, strict=True))
            self.reset()

    def apply(self, state: ControllerState) -> None:
        if self._output is not None and not self._last_write_safe and state == self._state:
            return
        self._state = state
        self._write(safe=False)

    def gear(self, action: str) -> bool:
        if self._sdk is None:
            raise BackendError("The vJoy device is not acquired.")
        button = self._buttons.get(action, 0)
        if not button:
            return False
        if len(self._gear_queue) == 16:
            logger.warning("vJoy gear command queue is full")
            return False
        self._gear_queue.append(button)
        self.tick()
        return True

    def tick(self) -> None:
        now = self._clock()
        if self._sdk is not None and now >= self._next_ownership_check:
            self._next_ownership_check = now + 1
            if self._sdk.status(self.profile.device) is not DeviceStatus.OWNED:
                self._fault = "ownership lost"
                raise BackendError(f"vJoy device {self.profile.device} is no longer owned by DriveLink.")
        if self._gear_deadline is not None and now < self._gear_deadline:
            return
        if self._gear_button:
            self._gear_button = 0
            self._gear_deadline = now + .05
            self._write(safe=False)
        elif self._gear_queue:
            self._gear_button = self._gear_queue.popleft()
            self._gear_deadline = now + .08
            self._write(safe=False)
        else:
            self._gear_deadline = None

    def reset(self) -> None:
        self._state = NEUTRAL
        self._gear_queue.clear()
        self._gear_button = 0
        self._gear_deadline = None
        if self._sdk is not None:
            self._write(safe=True)

    def close(self) -> None:
        if self._sdk is None:
            return
        try:
            self.reset()
        finally:
            self._release()

    def _release(self) -> None:
        sdk, self._sdk = self._sdk, None
        self._output = None
        if sdk is not None:
            sdk.release(self.profile.device)
        self.profile = self._desktop_profile
        self._buttons = dict(zip(self.profile.button_names, self.profile.buttons, strict=True))

    def _write(self, *, safe: bool) -> None:
        sdk = self._sdk
        if sdk is None:
            raise BackendError("The vJoy device is not acquired.")
        values = self._centered.copy()
        for name, binding in zip(AXIS_INPUTS, self.profile.axes, strict=True):
            if binding.axis is not None:
                values[binding.axis] = self._axes[binding.axis].map(
                    binding.safe if safe else getattr(self._state, name),
                    signed=name == "steering", inverted=binding.inverted, safe=binding.safe,
                )
        buttons = {self._buttons.get(name, 0) for name in self._state.buttons} if not safe else set()
        if self._gear_button and not safe:
            buttons.add(self._gear_button)
        buttons.discard(0)
        report = PositionV3()
        report.bDevice = self.profile.device
        report.bHats = report.bHatsEx1 = report.bHatsEx2 = report.bHatsEx3 = 0xFFFFFFFF
        for axis, value in values.items():
            setattr(report, AXIS_FIELDS[axis][1], value)
        banks = ("lButtons", "lButtonsEx1", "lButtonsEx2", "lButtonsEx3")
        for button in buttons:
            bank, bit = divmod(button - 1, 32)
            name = banks[bank]
            setattr(report, name, getattr(report, name) | (1 << bit))
        if not sdk.write(self.profile.device, report):
            self._fault = "output failed"
            raise BackendError(f"vJoy rejected output for device {self.profile.device}. Check the device in Windows and restart the receiver.")
        self._output = ControllerOutput(self.profile.device, tuple(values.items()), tuple(sorted(buttons)))
        self._last_write_safe = safe
