import argparse
import asyncio
import logging
from collections.abc import Sequence
from dataclasses import replace
from pathlib import Path

from .configuration import ListenerConfig
from .network import Receiver
from .pairing import settings_directory
from .joystick_profile import JoystickProfile
from .virtual_joystick import BackendError
from .vjoy import VJoyBackend, probe_vjoy

logger = logging.getLogger(__name__)


def port_number(value: str) -> int:
    try:
        port = int(value)
    except ValueError as error:
        raise argparse.ArgumentTypeError("port must be an integer") from error
    if not 0 <= port <= 65535:
        raise argparse.ArgumentTypeError("port must be between 0 and 65535")
    return port


def main(argv: Sequence[str] | None = None) -> int:
    defaults = ListenerConfig()
    parser = argparse.ArgumentParser(description="Start the DriveLink receiver.")
    parser.add_argument("--tcp-port", type=port_number, default=defaults.tcp_port)
    parser.add_argument("--udp-port", type=port_number, default=defaults.udp_port)
    parser.add_argument("--allow-lan", action="store_true", help="Listen on trusted IPv4 LANs.")
    parser.add_argument("--lan-address", help="Private PC IPv4 address required for LAN mode.")
    parser.add_argument("--backend", choices=("mock", "vjoy"), default="mock")
    parser.add_argument("--device", type=int, help="Override the vJoy device ID (1–16).")
    parser.add_argument("--vjoy-profile", type=Path, help="JSON axis and button mappings.")
    parser.add_argument("--list-vjoy", action="store_true", help="Check the driver and enumerate devices.")
    parser.add_argument(
        "--log-level", choices=("DEBUG", "INFO", "WARNING", "ERROR"), default="INFO"
    )
    args = parser.parse_args(argv)
    if args.list_vjoy:
        probe = probe_vjoy()
        print(probe.message)
        if probe.path is not None:
            print(probe.path)
            print(f"SDK 0x{probe.sdk_version or 0:04X}, driver 0x{probe.driver_version or 0:04X}")
        for device in probe.devices:
            axes = ", ".join(f"{axis}={bounds.minimum}..{bounds.maximum}" for axis, bounds in device.axes)
            print(f"Device {device.id}: {device.status.name.lower()}, {device.buttons} buttons, axes {axes}")
        return 0 if probe.compatible and probe.devices else 1
    if args.backend != "vjoy" and (args.device is not None or args.vjoy_profile is not None):
        parser.error("--device and --vjoy-profile require --backend vjoy")

    logging.basicConfig(
        level=args.log_level, format="%(asctime)s %(levelname)s %(name)s: %(message)s"
    )
    try:
        config = ListenerConfig(args.tcp_port, args.udp_port, args.allow_lan, lan_address=args.lan_address)
        joystick = None
        if args.backend == "vjoy":
            profile = JoystickProfile.load(args.vjoy_profile) if args.vjoy_profile else JoystickProfile()
            if args.device is not None:
                profile = replace(profile, device=args.device)
            joystick = VJoyBackend(profile)
    except (ValueError, OSError) as error:
        parser.error(str(error))
    try:
        receiver = Receiver(config, joystick=joystick, settings=settings_directory())
        print(f"Pairing ticket: {receiver.identity.ticket}", flush=True)
        asyncio.run(receiver.run())
    except KeyboardInterrupt:
        logger.info("Receiver stopped")
    except (OSError, ValueError) as error:
        logger.error("Could not start the receiver: %s", error)
        return 1
    except BackendError as error:
        logger.error("%s", error)
        return 1
    except RuntimeError:
        logger.exception("Receiver stopped after an output error")
        return 1
    return 0
