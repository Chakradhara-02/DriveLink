import asyncio
import ctypes
import math
import os
import struct
from collections.abc import Callable
from functools import lru_cache

from . import wire

MAPPING = "Local\\DriveLink.ETS2.Telemetry.1"
LAYOUT = struct.Struct("<IIIIQ25d")
MAPPING_V2 = "Local\\DriveLink.ETS2.Telemetry.2"
LAYOUT_V2 = struct.Struct("<IIIIQ28d")
MAPPING_V3 = "Local\\DriveLink.ETS2.Telemetry.3"
LAYOUT_V3 = struct.Struct("<IIIIQ31d")
LAYOUTS = {layout.size: (version, layout) for version, layout in enumerate((LAYOUT, LAYOUT_V2, LAYOUT_V3), 1)}
TRANSMISSION_MODES = ("arcade", "automatic", "manual", "hshifter")
STALE_MS = 2500
INTERVAL = 0.1


@lru_cache(maxsize=1)
def _mapping_api():
    kernel = ctypes.WinDLL("kernel32", use_last_error=True)
    kernel.OpenFileMappingW.argtypes = (ctypes.c_uint32, ctypes.c_int, ctypes.c_wchar_p)
    kernel.OpenFileMappingW.restype = ctypes.c_void_p
    kernel.MapViewOfFile.argtypes = (ctypes.c_void_p, ctypes.c_uint32, ctypes.c_uint32,
                                    ctypes.c_uint32, ctypes.c_size_t)
    kernel.MapViewOfFile.restype = ctypes.c_void_p
    kernel.UnmapViewOfFile.argtypes = (ctypes.c_void_p,)
    kernel.CloseHandle.argtypes = (ctypes.c_void_p,)
    kernel.GetTickCount64.restype = ctypes.c_uint64
    return kernel


def _read_mapping() -> tuple[bytes, int] | None:
    if os.name != "nt":
        return None
    kernel = _mapping_api()
    for name, layout in ((MAPPING_V3, LAYOUT_V3), (MAPPING_V2, LAYOUT_V2), (MAPPING, LAYOUT)):
        handle = kernel.OpenFileMappingW(4, False, name)
        if handle:
            return _read_view(kernel, handle, layout.size)
        if ctypes.get_last_error() != 2:
            raise ctypes.WinError(ctypes.get_last_error())
    return None


def _read_view(kernel, handle, size: int) -> tuple[bytes, int]:
    try:
        view = kernel.MapViewOfFile(handle, 4, 0, 0, size)
        if not view:
            raise ctypes.WinError(ctypes.get_last_error())
        try:
            for _ in range(4):
                first = ctypes.c_uint32.from_address(view).value
                frame = ctypes.string_at(view, size)
                last = ctypes.c_uint32.from_address(view).value
                if first == last and not first & 1 and first == struct.unpack_from("<I", frame)[0]:
                    return frame, kernel.GetTickCount64()
            raise ValueError("Telemetry write in progress")
        finally:
            kernel.UnmapViewOfFile(view)
    finally:
        kernel.CloseHandle(handle)


def _number(value: float, low: float = 0, high: float = math.inf) -> float | None:
    return value if math.isfinite(value) and low <= value <= high else None


def _flag(value: float) -> bool | None:
    return bool(value) if value in (0, 1) else None


def _gear(value: float) -> int | None:
    return int(value) if -100 <= value <= 100 and value.is_integer() else None


def decode_snapshot(snapshot: bytes, now_ms: int) -> tuple[str, dict]:
    expected, layout = LAYOUTS.get(len(snapshot), (1, LAYOUT))
    seq, version, state, reserved, stamp, *values = layout.unpack(snapshot)
    if seq & 1 or version != expected or reserved or state not in (1, 2):
        raise ValueError("Invalid telemetry bridge snapshot")
    if now_ms < stamp:
        return "stale", {}
    if state == 1:
        # Menus can stop frame callbacks entirely while the game owns the mapping.
        return "paused", {}
    if now_ms - stamp > STALE_MS:
        return "stale", {}

    (speed, rpm, gear, fuel, capacity, coolant, engine, parking, left, right,
     low, high, cruise, *remaining) = values
    truck_wear = remaining[:5]
    connected, *trailer_wear = remaining[5:9]
    distance, eta, limit = remaining[9:12]

    def worst_wear(parts: list[float]) -> float | None:
        return max(parts) if all(_number(part, 0, 1) is not None for part in parts) else None

    cruise = _number(cruise)
    route = _number(distance, 0.001) is not None or _number(eta, 0.001) is not None
    fields = {
        "speed_mps": _number(speed, -500, 500),
        "rpm": _number(rpm),
        "gear": _gear(gear),
        "fuel_l": _number(fuel),
        "fuel_capacity_l": _number(capacity, 0.001),
        "coolant_c": _number(coolant, -100, 500),
        "engine_on": _flag(engine),
        "parking_brake": _flag(parking),
        "left_indicator": _flag(left),
        "right_indicator": _flag(right),
        "low_beam": _flag(low),
        "high_beam": _flag(high),
        "cruise_on": cruise > 0 if cruise is not None else None,
        "cruise_mps": cruise if cruise else None,
        "truck_wear": worst_wear(truck_wear),
        "trailer_wear": worst_wear(trailer_wear) if _flag(connected) is True else None,
        "distance_m": _number(distance) if route else None,
        "eta_s": _number(eta) if route else None,
        "speed_limit_mps": _number(limit, 0.001),
    }
    if version >= 2:
        effective, steering_input, displayed = remaining[12:15]
        fields.update(steering_effective=_number(effective, -1, 1),
                      steering_input=_number(steering_input, -1, 1),
                      displayed_gear=_gear(displayed))
    if version >= 3:
        brake, vertical, mode = remaining[15:]
        fields.update(sample_ms=stamp, effective_brake=_number(brake, 0, 1),
                      vertical_accel_mps2=_number(vertical, -200, 200),
                      transmission_mode=TRANSMISSION_MODES[int(mode)] if mode in range(4) else None,
                      body_wear=worst_wear(truck_wear[2:4]))
    return "live", {name: value for name, value in fields.items() if value is not None}


class TelemetryAdapter:
    def __init__(self, read: Callable[[], tuple[bytes, int] | None] = _read_mapping):
        self._read = read
        self._seen_game = False

    def sample(self) -> tuple[str, dict]:
        try:
            reading = self._read()
            if reading is None:
                return ("closed" if self._seen_game else "unavailable"), {}
            status, values = decode_snapshot(*reading)
            self._seen_game = True
            return status, values
        except (OSError, ValueError, struct.error):
            return "stale", {}


async def stream_telemetry(writer, adapter: TelemetryAdapter, active: Callable[[], bool]):
    """Drop a stalled dashboard without blocking the controller's connection."""
    while active():
        status, values = await asyncio.to_thread(adapter.sample)
        if not active():
            return
        writer.write(wire.encode({"type": "telemetry", "version": 1, "status": status, "values": values}))
        await asyncio.wait_for(writer.drain(), timeout=0.5)
        await asyncio.sleep(INTERVAL)
