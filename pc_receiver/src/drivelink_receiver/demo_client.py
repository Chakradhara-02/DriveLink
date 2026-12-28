"""Stream simulated input to a paired DriveLink receiver."""

import argparse
import asyncio
import contextlib
import hashlib
import hmac
import math
import ssl
from time import monotonic

from . import wire
from .configuration import LOOPBACK, ListenerConfig, private_ipv4
from .controller_state import ControllerState


async def pinned_connect(host: str, port: int, fingerprint: str):
    context = ssl.SSLContext(ssl.PROTOCOL_TLS_CLIENT)
    context.minimum_version = ssl.TLSVersion.TLSv1_3
    context.check_hostname = False
    context.verify_mode = ssl.CERT_NONE
    reader, writer = await asyncio.wait_for(asyncio.open_connection(
        host, port, ssl=context, ssl_handshake_timeout=3, ssl_shutdown_timeout=.3,
    ), timeout=4)
    certificate = writer.get_extra_info("ssl_object").getpeercert(binary_form=True)
    actual = hashlib.sha256(certificate).hexdigest()
    if not hmac.compare_digest(actual, fingerprint):
        writer.close()
        with contextlib.suppress(OSError):
            await writer.wait_closed()
        raise ValueError("Receiver certificate does not match the pairing ticket")
    return reader, writer


async def _answer_pings(reader, writer) -> None:
    while line := await reader.readline():
        message = wire.decode(line)
        if message.get("type") == "ping":
            writer.write(wire.encode({"type": "pong", "id": message["id"]}))
            await writer.drain()


async def run(host: str, port: int, ticket: str, duration: float, hz: int) -> None:
    if host != LOOPBACK and not private_ipv4(host):
        raise ValueError("Use a private IPv4 address or 127.0.0.1")
    pin, separator, code = ticket.lower().partition(":")
    if not separator or len(pin) != 64 or any(c not in "0123456789abcdef" for c in pin):
        raise ValueError("Enter the full pairing ticket from the receiver")
    reader, writer = await pinned_connect(host, port, pin)
    try:
        sent = monotonic()
        writer.write(wire.encode({
            "type": "hello", "version": wire.VERSION, "name": "DriveLink Demo Phone",
            "code": code, "rate_hz": hz,
        }))
        await writer.drain()
        welcome = wire.decode(await asyncio.wait_for(reader.readline(), timeout=4))
        if welcome.get("type") != "welcome":
            raise ValueError(welcome.get("reason", "Pairing failed"))
        offset = welcome["server_ms"] - (sent + monotonic()) * 500
        identifier, key = bytes.fromhex(welcome["session"]), bytes.fromhex(welcome["key"])
        loop = asyncio.get_running_loop()
        transport, _ = await loop.create_datagram_endpoint(
            asyncio.DatagramProtocol, remote_addr=(host, welcome["udp_port"])
        )
        try:
            print(f"Connected. Sending simulated inputs at {hz} Hz.", flush=True)
            started = monotonic()
            async with asyncio.TaskGroup() as tasks:
                pings = tasks.create_task(_answer_pings(reader, writer))
                try:
                    sequence = 0
                    while not pings.done():
                        now = monotonic()
                        elapsed = now - started
                        if duration and elapsed >= duration:
                            break
                        state = ControllerState(
                            math.sin(elapsed * 1.6) * .85, .5 + math.sin(elapsed * 1.3) * .4,
                            max(0, math.sin(elapsed * 1.7 - 1)) * .7,
                            max(0, math.cos(elapsed * 2)) * .8, frozenset({"headlights"}),
                        )
                        transport.sendto(wire.encode_input(identifier, key, sequence, int(now * 1000 + offset), state))
                        sequence += 1
                        await asyncio.sleep(1 / hz)
                finally:
                    pings.cancel()
        finally:
            transport.close()
    finally:
        writer.close()
        with contextlib.suppress(OSError):
            await writer.wait_closed()


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--host", default=LOOPBACK)
    parser.add_argument("--tcp-port", type=int, default=ListenerConfig().tcp_port)
    parser.add_argument("--ticket", help="Full pairing ticket from the receiver")
    parser.add_argument("--duration", type=float, default=20)
    parser.add_argument("--rate", type=int, default=wire.DEFAULT_RATE)
    args = parser.parse_args()
    if not 1 <= args.tcp_port <= 65535 or not math.isfinite(args.duration) or args.duration < 0:
        parser.error("TCP port must be 1–65535 and duration must be finite and non-negative")
    try:
        ticket = args.ticket if args.ticket is not None else input("Pairing ticket: ").strip()
        asyncio.run(run(args.host, args.tcp_port, ticket, args.duration, wire.rate(args.rate)))
    except KeyboardInterrupt:
        return 0
    except (OSError, ValueError, EOFError, ExceptionGroup) as error:
        parser.exit(1, f"Demo client: {error}\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
