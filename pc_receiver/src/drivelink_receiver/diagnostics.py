"""Opt-in receiver measurements. The normal receiver keeps no timing samples."""

from collections import Counter, deque
from math import ceil
from time import perf_counter_ns


def distribution(values) -> dict:
    ordered = sorted(values)
    if not ordered:
        return {"samples": 0, "p50": None, "p95": None, "p99": None, "max": None}

    def percentile(q):
        return round(ordered[max(0, ceil(len(ordered) * q) - 1)], 3)

    return {"samples": len(ordered), "p50": percentile(.50), "p95": percentile(.95),
            "p99": percentile(.99), "max": round(ordered[-1], 3)}


def frequency(count, first, last):
    return round((count - 1) / ((last - first) / 1e9), 3) if count >= 2 and last > first else None


class ReceiverDiagnostics:
    def __init__(self, sample_limit: int = 20_000):
        self.counts = Counter()
        self.processing_us = deque(maxlen=sample_limit)
        self.arrival_intervals_ms = deque(maxlen=sample_limit)
        self.accepted_age_ms = deque(maxlen=sample_limit)
        self.resets = deque(maxlen=32)
        self.first = self.latest = 0
        self._last_interval = 0

    def observe(self, result: str, started_ns: int) -> None:
        self.counts[result] += 1
        if result != "accepted":
            return
        self.processing_us.append((perf_counter_ns() - started_ns) / 1000)
        if self._last_interval:
            self.arrival_intervals_ms.append((started_ns - self._last_interval) / 1e6)
        if not self.first:
            self.first = started_ns
        self.latest = self._last_interval = started_ns

    def reset(self, reason: str) -> None:
        self.resets.append((perf_counter_ns(), reason))
        self._last_interval = 0

    def report(self) -> dict:
        return {
            "packets": dict(self.counts),
            "input_update_hz": frequency(self.counts["accepted"], self.first, self.latest),
            "arrival_gap_ms": distribution(self.arrival_intervals_ms),
            "estimated_packet_age_ms": distribution(self.accepted_age_ms),
            "processing_us": distribution(self.processing_us),
            "resets": list(self.resets),
        }
