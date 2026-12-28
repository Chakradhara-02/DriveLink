"""Run isolated DriveLink loopback diagnostics with reproducible UDP impairments."""

import argparse
import asyncio
import contextlib
import ctypes
import json
import math
import multiprocessing as mp
import os
import random
import sys
from collections import deque
from pathlib import Path
from time import monotonic, perf_counter_ns, process_time

from . import wire
from .configuration import LOOPBACK, ListenerConfig
from .controller_state import ControllerState, NEUTRAL
from .demo_client import pinned_connect
from .diagnostics import ReceiverDiagnostics, distribution, frequency
from .joystick_profile import JoystickProfile
from .network import Receiver
from .virtual_joystick import MockJoystick
from .vjoy import VJoyBackend


def working_set_mib() -> tuple[float | None, float | None]:
    if os.name == "nt":
        class Counters(ctypes.Structure):
            _fields_ = [("size", ctypes.c_uint32), ("faults", ctypes.c_uint32)] + [
                (name, ctypes.c_size_t) for name in ("peak", "current", "quota_peak_paged", "quota_paged",
                                                     "quota_peak_nonpaged", "quota_nonpaged", "page", "peak_page")
            ]

        counts = Counters()
        counts.size = ctypes.sizeof(counts)
        kernel = ctypes.WinDLL("kernel32")
        kernel.GetCurrentProcess.restype = ctypes.c_void_p
        api = ctypes.WinDLL("psapi").GetProcessMemoryInfo
        api.argtypes = (ctypes.c_void_p, ctypes.POINTER(Counters), ctypes.c_uint32)
        if api(kernel.GetCurrentProcess(), ctypes.byref(counts), counts.size):
            return round(counts.current / 2**20, 2), round(counts.peak / 2**20, 2)
    if sys.platform.startswith("linux"):
        status = Path("/proc/self/status").read_text(encoding="ascii").splitlines()
        values = {line.split(":", 1)[0]: int(line.split()[1]) / 1024
                  for line in status if line.startswith(("VmRSS:", "VmHWM:"))}
        return round(values["VmRSS"], 2), round(values["VmHWM"], 2)
    return None, None


def _run_receiver(connection, stop, vjoy_profile) -> None:
    async def run():
        diagnostics = ReceiverDiagnostics()
        joystick = (VJoyBackend(JoystickProfile.load(vjoy_profile)) if vjoy_profile else MockJoystick())
        receiver = Receiver(ListenerConfig(0, 0, discovery_port=0),
                            joystick=joystick, diagnostics=diagnostics)
        task = asyncio.create_task(receiver.run(stop))
        while receiver.tcp_port is None:
            if task.done():
                await task
            await asyncio.sleep(.005)
        wall, cpu = monotonic(), process_time()
        rss_before, _ = working_set_mib()
        connection.send((receiver.tcp_port, receiver.identity.ticket))
        await task
        rss_after, peak = working_set_mib()
        report = diagnostics.report()
        report.update(cpu_one_core_pct=round(100 * (process_time() - cpu) / (monotonic() - wall), 3),
                      rss_start_mib=rss_before, rss_end_mib=rss_after, peak_rss_mib=peak,
                      neutral_snapshot_after_shutdown=receiver.snapshots.read().controller == NEUTRAL)
        connection.send(report)

    try:
        asyncio.run(run())
    except Exception as error:
        connection.send({"error": str(error)})
    finally:
        connection.close()


class BenchmarkClient:
    def __init__(self):
        self.count = self.forwarded = self.dropped = self.skipped_slots = self.injected_invalid = 0
        self.first = self.latest = 0
        self.rtt = deque(maxlen=2048)
        self.gaps = deque(maxlen=20_000)
        self.interrupted_at = None
        self.reconnected_at = None

    async def __aenter__(self):
        return self

    async def __aexit__(self, *_):
        await self.close()

    async def pair(self, port, ticket, hz):
        pin, code = ticket.split(":", 1)
        self.reader, self.writer = await pinned_connect(LOOPBACK, port, pin)
        sent = monotonic()
        self.writer.write(wire.encode({"type": "hello", "name": "DriveLink benchmark",
                                       "version": wire.VERSION, "code": code, "rate_hz": hz}))
        await self.writer.drain()
        reply = wire.decode(await asyncio.wait_for(self.reader.readline(), 4))
        if reply.get("type") != "welcome":
            raise ValueError(reply.get("reason", "No benchmark session"))
        self.offset_ms = reply["server_ms"] - (sent + monotonic()) * 500
        self.identifier, self.key = bytes.fromhex(reply["session"]), bytes.fromhex(reply["key"])
        self.loop = asyncio.get_running_loop()
        self.udp, _ = await self.loop.create_datagram_endpoint(
            asyncio.DatagramProtocol, remote_addr=(LOOPBACK, reply["udp_port"]))
        self.sequence = 0
        self.pings = asyncio.create_task(self._reply_to_control())

    async def _reply_to_control(self):
        probe_id = 0
        previous = 0
        while line := await self.reader.readline():
            msg = wire.decode(line)
            now = perf_counter_ns()
            if msg.get("type") == "ping":
                self.writer.write(wire.encode({"type": "pong", "id": msg["id"]}))
                probe_id += 1
                previous = now
                self.writer.write(wire.encode({"type": "probe", "id": probe_id}))
                await self.writer.drain()
            elif msg.get("type") == "probe_ack" and msg.get("id") == probe_id:
                self.rtt.append((now - previous) / 1e6)

    async def run(self, seconds, hz, rng, *, delay_ms=0, jitter_ms=0, loss=0, malformed=False):
        start = monotonic()
        deadline = start
        interval = 1 / hz
        last = 0
        handles = deque()
        try:
            while deadline < start + seconds:
                await asyncio.sleep(max(0, deadline - monotonic()))
                now = monotonic()
                late = int((now - deadline) / interval)
                self.skipped_slots += late
                deadline += (late + 1) * interval
                timestamp = perf_counter_ns()
                if last:
                    self.gaps.append((timestamp - last) / 1e6)
                else:
                    self.first = self.first or timestamp
                last = self.latest = timestamp
                self.count += 1
                self.sequence += 1
                angle = now - start
                state = ControllerState(math.sin(angle) * .8, .5, .25, .1)
                packet = wire.encode_input(self.identifier, self.key, self.sequence,
                                           int(now * 1000 + self.offset_ms), state)
                if loss and rng.random() < loss:
                    self.dropped += 1
                else:
                    self.forwarded += 1
                    if delay_ms:
                        delay = max(0, delay_ms + rng.uniform(-jitter_ms, jitter_ms)) / 1000
                        while handles and handles[0].when() <= self.loop.time():
                            handles.popleft()
                        handles.append(self.loop.call_later(delay, self.udp.sendto, packet))
                    else:
                        self.udp.sendto(packet)
                if malformed and self.sequence % 4 == 0:
                    for bad in (packet[:-1], b"X" * 91, packet[:-1] + bytes([packet[-1] ^ 1]),
                                wire.encode_input(self.identifier, self.key, self.sequence + 100,
                                                  int(now * 1000 + self.offset_ms - 700), state), packet):
                        self.udp.sendto(bad)
                        self.injected_invalid += 1
            await asyncio.sleep(max(.06, (delay_ms + jitter_ms) / 1000 + .05))
        finally:
            for handle in handles:
                handle.cancel()

    async def close(self):
        if hasattr(self, "udp"):
            self.udp.close()
        if hasattr(self, "pings"):
            self.pings.cancel()
            with contextlib.suppress(asyncio.CancelledError, OSError):
                await self.pings
        if hasattr(self, "writer"):
            self.writer.close()
            with contextlib.suppress(OSError):
                await self.writer.wait_closed()


async def _simulate(port, ticket, hz, seconds, scenario, seed):
    rng = random.Random(seed)
    impairment = {"delay_ms": 35, "jitter_ms": 20, "loss": .08} if scenario == "degraded" else {}
    async with BenchmarkClient() as client:
        await client.pair(port, ticket, hz)
        if scenario == "outage":
            await client.run(seconds / 2, hz, rng)
            client.interrupted_at = client.latest
            # The TCP heartbeat stays up until the receiver's UDP watchdog fires.
            await asyncio.wait_for(client.pings, 3.5)
            await client.close()
            await asyncio.sleep(.3)
            await client.pair(port, ticket, hz)
            client.reconnected_at = perf_counter_ns()
            await client.run(seconds / 2, hz, rng)
        else:
            await client.run(seconds, hz, rng, malformed=scenario == "malformed", **impairment)
        active_hz = frequency(client.count, client.first, client.latest)
        if scenario == "outage":
            active_hz = round(1000 / (sum(client.gaps) / len(client.gaps)), 3) if client.gaps else None
        return {"attempted": client.count, "forwarded": client.forwarded,
                "injected_drops": client.dropped, "skipped_slots": client.skipped_slots,
                "injected_invalid": client.injected_invalid, "transmission_hz": active_hz,
                "send_gap_ms": distribution(client.gaps), "tls_rtt_ms": distribution(client.rtt),
                "interrupted_at_ns": client.interrupted_at, "reconnected_at_ns": client.reconnected_at}


async def _run_dart(dart, mobile, port, ticket, hz, seconds, *, idle=False):
    child = await asyncio.create_subprocess_exec(
        dart, "tool/input_benchmark.dart", str(port), str(hz), str(round(seconds * 1000)),
        "idle" if idle else "drive", cwd=mobile,
        stdin=asyncio.subprocess.PIPE, stdout=asyncio.subprocess.PIPE, stderr=asyncio.subprocess.PIPE)
    try:
        output, error = await asyncio.wait_for(child.communicate((ticket + "\n").encode()), seconds + 25)
        if child.returncode:
            raise ValueError(error.decode(errors="replace"))
        result = json.loads(output)
        result["tls_rtt_ms"] = distribution(result.pop("rtt_ms"))
        result["send_gap_ms"] = distribution(result.pop("gap_ms"))
        return result
    finally:
        if child.returncode is None:
            child.kill()
            await child.wait()


def trial(scenario, hz, seconds, seed, dart=None, mobile=None, *, vjoy_profile=None):
    context = mp.get_context("spawn")
    reader, writer = context.Pipe(duplex=False)
    stop = context.Event()
    process = context.Process(target=_run_receiver, args=(writer, stop, vjoy_profile))
    process.start()
    writer.close()
    try:
        if not reader.poll(8):
            raise TimeoutError("Receiver did not start")
        ready = reader.recv()
        if isinstance(ready, dict):
            raise ValueError(ready["error"])
        port, ticket = ready
        if scenario in ("dart", "dart_idle"):
            client = asyncio.run(_run_dart(dart, mobile, port, ticket, hz, seconds, idle=scenario == "dart_idle"))
        else:
            client = asyncio.run(_simulate(port, ticket, hz, seconds, scenario, seed))
        stop.set()
        if not reader.poll(6):
            raise TimeoutError("Receiver did not finish")
        receiver = reader.recv()
        if "error" in receiver:
            raise ValueError(receiver["error"])
        accepted = receiver["packets"].get("accepted", 0)
        client["end_to_end_loss_pct"] = round(100 * (client["attempted"] - accepted) / client["attempted"], 3)
        cutoff = client.pop("interrupted_at_ns", None)
        reconnected = client.pop("reconnected_at_ns", None)
        if cutoff:
            reset = next((tick for tick, reason in receiver["resets"] if reason == "input timeout"), None)
            client["watchdog_reset_ms"] = round((reset - cutoff) / 1e6, 3) if reset else None
            client["reconnected_after_ms"] = round((reconnected - cutoff) / 1e6, 3) if reconnected else None
        receiver["resets"] = [reason for _, reason in receiver["resets"]]
        return {"scenario": scenario, "target_hz": 10 if scenario == "dart_idle" else hz,
                "configured_hz": hz, "active_duration_s": seconds,
                "sender": client, "receiver": receiver}
    finally:
        stop.set()
        reader.close()
        process.join(4)
        if process.is_alive():
            process.terminate()
            process.join(2)


def main() -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--duration", type=float, default=10)
    parser.add_argument("--rates", type=int, nargs="+", default=[60, 120])
    parser.add_argument("--scenarios", nargs="+", choices=("clean", "degraded", "malformed", "outage"),
                        default=["clean", "degraded", "malformed", "outage"])
    parser.add_argument("--seed", type=int, default=6401)
    parser.add_argument("--dart", help="Optional path to the Flutter SDK's Dart binary")
    parser.add_argument("--mobile", type=Path, default=Path("../mobile_app"))
    parser.add_argument("--output", type=Path, help="Also write a JSON report to this path")
    parser.add_argument("--vjoy-profile", type=Path, help="Explicitly drive a free real vJoy device using this profile")
    args = parser.parse_args()
    if not 3 <= args.duration <= 120 or any(not 10 <= hz <= 120 for hz in args.rates):
        parser.error("Use 3–120 seconds and input rates from 10 to 120 Hz")
    try:
        runs = [trial(scenario, hz, args.duration, args.seed, vjoy_profile=args.vjoy_profile) for scenario in args.scenarios
                for hz in (args.rates if scenario == "clean" else args.rates[:1])]
        if args.dart:
            runs.extend(trial("dart", hz, args.duration, args.seed, args.dart, args.mobile,
                              vjoy_profile=args.vjoy_profile) for hz in args.rates)
            runs.append(trial("dart_idle", args.rates[0], args.duration, args.seed, args.dart, args.mobile,
                              vjoy_profile=args.vjoy_profile))
        output = json.dumps({"seed": args.seed, "backend": "vJoy" if args.vjoy_profile else "mock",
                             "transport": "IPv4 loopback", "runs": runs}, indent=2)
        if args.output:
            args.output.write_text(output + "\n", encoding="utf-8")
        print(output)
    except (OSError, ValueError, EOFError) as error:
        parser.exit(1, f"Benchmark: {error}\n")
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
