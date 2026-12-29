import asyncio
import contextlib
import errno
import logging
import secrets
import socket
import sys
from collections import deque
from dataclasses import dataclass, replace
from pathlib import Path
from threading import Event
from time import monotonic, perf_counter_ns

from . import wire
from .automatic_controls import AutomaticControls
from .configuration import ListenerConfig
from .controller_state import NEUTRAL, ControllerState, DeviceInfo, ReceiverSnapshot, SnapshotStore
from .diagnostics import ReceiverDiagnostics
from .identity import create_identity
from .pairing import PairingAuthority
from .telemetry import TelemetryAdapter, stream_telemetry
from .virtual_joystick import BackendError, ControllerBackend, MockJoystick

logger = logging.getLogger(__name__)


@dataclass(slots=True)
class _Session:
    name: str
    address: str
    identifier: bytes
    key: bytes
    writer: asyncio.StreamWriter
    input_deadline: float
    telemetry_token: str
    telemetry_open: bool = False
    sequence: int = -1
    latency_ms: float | None = None
    last_pong: float = 0
    heartbeat_deadline: float = 0
    timestamp_ms: int = -1
    command_id: int = -1
    layout_id: int = -1
    layout_active: bool = False
    automatic: AutomaticControls | None = None
    automatic_id: int = -1
    gear: str | None = None
    gear_until: float = 0


class _InputListener(asyncio.DatagramProtocol):
    def __init__(self, receiver: "Receiver") -> None:
        self._receiver = receiver

    def datagram_received(self, data: bytes, addr: tuple[str, int]) -> None:
        diagnostics = self._receiver.diagnostics
        if diagnostics is None:
            self._receiver.accept_input(data, addr[0])
        else:
            started = perf_counter_ns()
            diagnostics.observe(self._receiver.accept_input(data, addr[0]), started)

    def error_received(self, exc: Exception) -> None:
        logger.warning("UDP endpoint error: %s", exc)


class _Discovery(asyncio.DatagramProtocol):
    def __init__(self, receiver: "Receiver", config: ListenerConfig) -> None:
        self.receiver = receiver
        self.config = config
        self.last_reply = 0.0

    def connection_made(self, transport) -> None:
        self.transport = transport

    def datagram_received(self, data, addr) -> None:
        now = monotonic()
        if (
            data != b"DLNK_DISCOVER_V2" or not self.config.accepts(addr[0])
            or self.receiver.tcp_port is None or now - self.last_reply < 0.02
        ):
            return
        self.last_reply = now
        self.transport.sendto(wire.encode({
            "type": "receiver", "version": wire.VERSION, "name": self.receiver.name,
            "host": self.config.host, "tcp_port": self.receiver.tcp_port,
            "pin": self.receiver.identity.fingerprint,
        }), addr)


class Receiver:
    """Keep socket, session, and output state on one asyncio event loop."""

    def __init__(
        self,
        config: ListenerConfig,
        snapshots: SnapshotStore | None = None,
        joystick: ControllerBackend | None = None,
        telemetry: TelemetryAdapter | None = None,
        diagnostics: ReceiverDiagnostics | None = None,
        settings: Path | None = None,
    ) -> None:
        self._config = config
        self.diagnostics = diagnostics
        self.snapshots = snapshots if snapshots is not None else SnapshotStore()
        self._joystick = joystick if joystick is not None else MockJoystick()
        self._telemetry = telemetry if telemetry is not None else TelemetryAdapter()
        self.identity = create_identity(settings)
        self.pairing = PairingAuthority(settings)
        self.pairing_code = self.identity.code
        self.name = socket.gethostname()[:48] or "DriveLink Receiver"
        self._next_pair_attempt = 0.0
        self._session: _Session | None = None
        self._control_tasks: set[asyncio.Task] = set()
        self._packets: deque[float] = deque(maxlen=65_536)
        self._state = NEUTRAL
        self._published: ReceiverSnapshot | None = None
        self._tcp_port: int | None = None
        self._udp_port: int | None = None
        self._output_error: Exception | None = None
        self.discovery_port: int | None = None

    @property
    def tcp_port(self) -> int | None:
        return self._tcp_port

    def pairing_qr(self) -> str:
        if not self._config.allow_lan or self._tcp_port is None:
            raise ValueError("Start the receiver in LAN mode to show a pairing QR code.")
        return self.pairing.issue(self._config.host, self._tcp_port, self.identity.fingerprint)

    async def run(self, stop: Event | None = None) -> None:
        stop = stop if stop is not None else Event()
        loop = asyncio.get_running_loop()
        try:
            server = await asyncio.start_server(
                self._accept_control, self._config.host, self._config.tcp_port,
                family=socket.AF_INET, limit=wire.MAX_MESSAGE, start_serving=False,
                ssl=self.identity.context, ssl_handshake_timeout=2, ssl_shutdown_timeout=.3,
            )
            async with server:
                transport, _ = await loop.create_datagram_endpoint(
                    lambda: _InputListener(self),
                    local_addr=(self._config.host, self._config.udp_port),
                    family=socket.AF_INET,
                )
                discovery = None
                try:
                    discovery = await self._start_discovery(loop)
                    self._joystick.start()
                    await server.start_serving()
                    self._tcp_port = server.sockets[0].getsockname()[1]
                    self._udp_port = transport.get_extra_info("sockname")[1]
                    self._publish()
                    logger.info("TCP listening on %s:%d", self._config.host, self._tcp_port)
                    logger.info("UDP listening on %s:%d", self._config.host, self._udp_port)
                    while not stop.is_set():
                        if self._output_error is not None:
                            raise BackendError(f"Controller output stopped: {self._output_error}") from self._output_error
                        if self._session is not None:
                            now = monotonic()
                            if now >= self._session.heartbeat_deadline:
                                self._disconnect(self._session, "heartbeat timeout")
                            elif now >= self._session.input_deadline:
                                self._disconnect(self._session, "input timeout")
                            elif (automatic := self._session.automatic) is not None and automatic.tick(now):
                                self._apply(self._session, replace(self._state, buttons=automatic.buttons))
                        if self._output_error is None:
                            self._joystick.tick()
                        self._publish()
                        await asyncio.sleep(0.05)
                finally:
                    server.close()
                    transport.close()
                    if discovery is not None:
                        discovery.close()
                    if self._session is not None:
                        self._disconnect(self._session, "receiver stopped")
                    tasks = tuple(self._control_tasks)
                    for task in tasks:
                        task.cancel()
                    await asyncio.gather(*tasks, return_exceptions=True)
        finally:
            self._tcp_port = self._udp_port = None
            self.discovery_port = None
            self.pairing.revoke_offer()
            failed = sys.exc_info()[0] is not None
            try:
                self._joystick.close()
            except Exception:
                if not failed:
                    raise
                logger.exception("Could not complete virtual joystick shutdown")
            finally:
                self._published = None
                self.snapshots.publish(ReceiverSnapshot(driver_status=self._joystick.status))

    async def _start_discovery(self, loop: asyncio.AbstractEventLoop) -> asyncio.DatagramTransport | None:
        try:
            transport, _ = await loop.create_datagram_endpoint(
                lambda: _Discovery(self, self._config),
                local_addr=("0.0.0.0" if self._config.allow_lan else self._config.host,
                            self._config.discovery_port),
                family=socket.AF_INET,
            )
        except OSError as error:
            if error.errno != errno.EADDRINUSE and getattr(error, "winerror", None) != 10048:
                raise
            logger.warning("Discovery UDP port %d is in use. Scan the pairing QR or enter the address manually.",
                           self._config.discovery_port)
            return None
        self.discovery_port = transport.get_extra_info("sockname")[1]
        logger.info("Discovery listening on UDP %d", self.discovery_port)
        return transport

    def _accept_control(self, reader: asyncio.StreamReader, writer: asyncio.StreamWriter) -> None:
        if len(self._control_tasks) >= 8 or not self._config.accepts(writer.get_extra_info("peername")[0]):
            writer.close()
            return
        task = asyncio.create_task(self._handle_control(reader, writer))
        self._control_tasks.add(task)
        task.add_done_callback(self._control_tasks.discard)

    async def _handle_control(
        self, reader: asyncio.StreamReader, writer: asyncio.StreamWriter
    ) -> None:
        address = writer.get_extra_info("peername")[0]
        session = None
        try:
            line = await asyncio.wait_for(reader.readline(), timeout=2)
            if not line:
                return
            message = wire.decode(line)
            if message.get("type") == "telemetry_subscribe":
                await self._handle_telemetry(message, address, reader, writer)
                return
            name = wire.device_name(message)
            hz = wire.rate(message.get("rate_hz", wire.DEFAULT_RATE))
            if monotonic() < self._next_pair_attempt:
                await self._send(writer, {"type": "error", "reason": "pairing temporarily throttled"})
                return
            busy = self._session is not None
            reason = self._check_pairing(message, busy)
            if reason is not None:
                self._next_pair_attempt = monotonic() + .3
                await self._send(writer, {"type": "error", "reason": reason})
                logger.info("Rejected pairing from %s", address)
                return
            if busy:
                await self._send(writer, {"type": "error", "reason": "receiver busy"})
                return
            now = monotonic()
            session = _Session(name, address, secrets.token_bytes(16), secrets.token_bytes(32),
                               writer, now + max(3, self._config.input_timeout),
                               telemetry_token=secrets.token_hex(32),
                               heartbeat_deadline=now + 2.5)
            self._session = session
            welcome = {
                "type": "welcome", "version": wire.VERSION, "session": session.identifier.hex(),
                "key": session.key.hex(), "udp_port": self._udp_port,
                "server_ms": int(monotonic() * 1000), "rate_hz": hz,
                "telemetry_version": 1, "telemetry_token": session.telemetry_token,
                "layout_version": 1,
                "automatic_version": 1,
            }
            if message.get("remember") is True and "resume" not in message:
                welcome["resume"] = self.pairing.trust()
            await self._send(writer, welcome)
            logger.info("Connected %s (%s)", name, address)
            await self._probe_latency(reader, session)
        except (OSError, TimeoutError, ValueError) as error:
            logger.debug("Control connection from %s closed: %s", address, type(error).__name__)
        except Exception:
            logger.exception("Unexpected control connection error from %s", address)
        finally:
            if session is not None:
                self._disconnect(session, "control connection closed")
            writer.close()
            try:
                with contextlib.suppress(OSError):
                    await asyncio.wait_for(writer.wait_closed(), timeout=0.25)
            except (TimeoutError, asyncio.CancelledError):
                writer.transport.abort()

    def _check_pairing(self, message: dict, busy: bool) -> str | None:
        fields = [field for field in ("code", "pairing_token", "resume") if field in message]
        if len(fields) != 1:
            return "invalid pairing code"
        field = fields[0]
        value = message[field]
        if field == "pairing_token":
            return None if self.pairing.use_offer(value, consume=not busy) else "invalid or expired QR token"
        if field == "resume":
            return None if self.pairing.accepts(value) else "trusted connection expired"
        if (isinstance(value, str) and len(value) == 8 and value.isascii()
                and secrets.compare_digest(value, self.pairing_code)):
            return None
        return "invalid pairing code"

    async def _handle_telemetry(
        self, message: dict, address: str, reader: asyncio.StreamReader, writer: asyncio.StreamWriter,
    ) -> None:
        session = self._session
        token = message.get("token")
        if (
            session is None or session.address != address or session.telemetry_open
            or type(message.get("version")) is not int or message["version"] != 1
            or not isinstance(token, str) or not token.isascii() or len(token) != 64
            or not secrets.compare_digest(token, session.telemetry_token)
        ):
            return
        session.telemetry_open = True
        try:
            await stream_telemetry(writer, self._telemetry,
                                   lambda: self._session is session and not reader.at_eof())
        finally:
            session.telemetry_open = False

    async def _probe_latency(self, reader: asyncio.StreamReader, session: _Session) -> None:
        ping_id = 0
        while self._session is session:
            ping_id += 1
            sent = monotonic()
            await self._send(session.writer, {"type": "ping", "id": ping_id})
            deadline = sent + 0.6
            while (remaining := deadline - monotonic()) > 0:
                try:
                    line = await asyncio.wait_for(reader.readline(), timeout=remaining)
                except TimeoutError:
                    break
                if not line:
                    return
                message = wire.decode(line)
                if (
                    message.get("type") == "pong"
                    and type(message.get("id")) is int
                    and message["id"] == ping_id
                    and session.last_pong < sent
                ):
                    session.last_pong = monotonic()
                    session.latency_ms = (session.last_pong - sent) * 1000
                    session.heartbeat_deadline = session.last_pong + 2.5
                elif message.get("type") == "probe" and type(message.get("id")) is int:
                    await self._send(session.writer, {
                        "type": "probe_ack", "id": message["id"], "server_ms": int(monotonic() * 1000),
                    })
                elif message.get("type") == "configure":
                    await self._send(session.writer, {
                        "type": "configured", "rate_hz": wire.rate(message.get("rate_hz")),
                    })
                elif message.get("type") == "gear":
                    command, action = message.get("id"), message.get("action")
                    if (
                        type(command) is not int or not session.command_id < command <= wire.MAX_SEQUENCE
                        or action not in ("gear_up", "gear_down")
                    ):
                        raise ValueError("Invalid gear command")
                    session.command_id = command
                    accepted = (session.automatic is None and session.sequence >= 0
                                and monotonic() < session.input_deadline)
                    if accepted:
                        try:
                            accepted = self._joystick.gear(action)
                        except Exception as error:
                            self._output_error = error
                            self._disconnect(session, "virtual joystick gear output failed")
                            return
                    if accepted:
                        session.gear = action
                        session.gear_until = monotonic() + .2
                    await self._send(session.writer, {"type": "gear_ack", "id": command, "accepted": accepted})
                elif message.get("type") == "layout":
                    if not await self._configure_layout(session, message):
                        return
                elif message.get("type") == "automatic":
                    if not await self._automatic_command(session, message):
                        return

    async def _automatic_command(self, session: _Session, message: dict) -> bool:
        command = message.get("id")
        automatic = session.automatic
        if (type(command) is not int or not session.automatic_id < command <= wire.MAX_SEQUENCE
                or type(message.get("version")) is not int or message["version"] != 1):
            raise ValueError("Invalid automatic command")
        session.automatic_id = command
        action, target = message.get("action"), message.get("target")
        cutoff = message.get("after_sequence")
        accepted = False
        if automatic is not None and monotonic() < session.input_deadline:
            if action == "reset" and type(cutoff) is int and -1 <= cutoff <= wire.MAX_SEQUENCE:
                session.sequence = max(session.sequence, cutoff)
                automatic.reset()
                if not self._apply(session, NEUTRAL):
                    return False
                accepted = True
            elif isinstance(action, str) and isinstance(target, str):
                accepted = automatic.command(action, target, monotonic())
                if accepted and not self._apply(session, replace(self._state, buttons=automatic.buttons)):
                    return False
        await self._send(session.writer, {"type": "automatic_ack", "id": command, "accepted": accepted})
        return True

    async def _configure_layout(self, session: _Session, message: dict) -> bool:
        request, cutoff = message.get("id"), message.get("after_sequence")
        if (type(message.get("version")) is not int or message["version"] != 1
                or type(request) is not int or not session.layout_id < request <= wire.MAX_SEQUENCE
                or type(cutoff) is not int or not -1 <= cutoff <= wire.MAX_SEQUENCE
                or "mapping" not in message):
            raise ValueError("Invalid layout command")
        session.layout_id = request
        session.sequence = max(session.sequence, cutoff)
        session.gear = None
        self._state = NEUTRAL
        if session.automatic is not None:
            session.automatic.reset()
        mapping = message["mapping"]
        reason = None
        try:
            self._joystick.reset()
            self._joystick.configure_layout(mapping)
            session.layout_active = mapping is not None
            session.automatic = (AutomaticControls(camera_pan="camera_left" in mapping["buttons"])
                                 if isinstance(mapping, dict) and mapping.get("automatic") is True else None)
        except ValueError as error:
            reason = str(error)
        except Exception as error:
            self._output_error = error
            self._disconnect(session, "virtual joystick remapping failed")
            return False
        await self._send(session.writer, {"type": "layout_ack", "id": request,
                                           "accepted": reason is None, "reason": reason})
        return True

    @staticmethod
    async def _send(writer: asyncio.StreamWriter, message: dict) -> None:
        writer.write(wire.encode(message))
        await asyncio.wait_for(writer.drain(), timeout=0.5)

    def accept_input(self, data: bytes, address: str) -> str:
        session = self._session
        now = monotonic()
        if session is None or session.address != address or now >= session.input_deadline:
            return "inactive"
        try:
            frame = wire.input_frame(data, session.identifier, session.key)
        except ValueError:
            return "malformed"
        age = int(now * 1000) - frame.timestamp_ms
        if not -250 <= age <= 500:
            return "stale"
        if frame.sequence <= session.sequence or frame.timestamp_ms < session.timestamp_ms:
            return "out_of_order"
        state = frame.controller
        if session.automatic is not None and (state.clutch or state.buttons != session.automatic.buttons):
            state = replace(state, clutch=0, buttons=session.automatic.buttons)
        if not self._apply(session, state):
            return "output_error"
        session.sequence = frame.sequence
        session.timestamp_ms = frame.timestamp_ms
        session.input_deadline = now + self._config.input_timeout
        self._packets.append(now)
        if self.diagnostics is not None:
            self.diagnostics.accepted_age_ms.append(age)
        return "accepted"

    def _apply(self, session: _Session, state: ControllerState) -> bool:
        try:
            self._joystick.apply(state)
        except Exception as error:
            self._output_error = error
            self._disconnect(session, "virtual joystick output failed")
            return False
        self._state = state
        return True

    def _disconnect(self, session: _Session, reason: str) -> None:
        if self._session is not session:
            return
        self._session = None
        self._state = NEUTRAL
        self._packets.clear()
        session.writer.close()
        try:
            if session.layout_active:
                self._joystick.configure_layout(None)
            else:
                self._joystick.reset()
        except Exception as error:
            if self._output_error is None:
                self._output_error = error
            logger.exception("Could not reset virtual joystick")
        self._publish()
        if self.diagnostics is not None:
            self.diagnostics.reset(reason)
        logger.info("Disconnected %s (%s)", session.name, reason)

    def _publish(self) -> None:
        now = monotonic()
        while self._packets and self._packets[0] <= now - 1:
            self._packets.popleft()
        session = self._session
        controller = self._state
        if session is not None and session.gear is not None and now < session.gear_until:
            controller = replace(controller, buttons=controller.buttons | {session.gear})
        device = None if session is None else DeviceInfo(
            session.name, session.address,
            session.latency_ms if now - session.last_pong < 2 else None,
        )
        snapshot = ReceiverSnapshot(
            tcp_port=self._tcp_port,
            udp_port=self._udp_port,
            device=device,
            packet_rate=len(self._packets),
            controller=controller,
            driver_status=self._joystick.status,
            output=self._joystick.output,
        )
        if snapshot != self._published:
            self._published = snapshot
            self.snapshots.publish(snapshot)
