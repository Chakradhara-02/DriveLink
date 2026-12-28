import json
import unittest
from pathlib import Path

from drivelink_receiver.telemetry import LAYOUT, LAYOUT_V2, LAYOUT_V3, TelemetryAdapter, decode_snapshot
from drivelink_receiver import wire

FIXTURE = json.loads((Path(__file__).resolve().parents[2] / "protocol/fixtures/telemetry-v1.json").read_text())
VALUES = FIXTURE["bridge_values"]


def snapshot(values=VALUES, *, state=2, tick=12000, sequence=2):
    return LAYOUT.pack(sequence, 1, state, 0, tick, *values)


class TelemetryTests(unittest.TestCase):
    def test_v3_haptic_fields_use_validated_sdk_values_and_fit_wire_limit(self):
        fixture = json.loads((Path(__file__).resolve().parents[2] /
                              "protocol/fixtures/telemetry-events-v1.json").read_text())
        data = LAYOUT_V3.pack(2, 3, 2, 0, 12000, *VALUES, .5, .75, -2, *fixture['bridge_extension'])
        status, values = decode_snapshot(data, 12050)
        self.assertEqual(status, 'live')
        self.assertEqual({name: values[name] for name in fixture['fields']}, fixture['fields'])
        self.assertEqual(values['sample_ms'], 12000)
        self.assertIn('body_wear', values)
        self.assertLessEqual(len(wire.encode({'type': 'telemetry', 'version': 1, 'status': status, 'values': values})), wire.MAX_MESSAGE)
        invalid = LAYOUT_V3.pack(2, 3, 2, 0, 12000, *VALUES, .5, .75, -2, 1.5, float('nan'), 2.5)
        _, values = decode_snapshot(invalid, 12050)
        self.assertTrue(set(fixture['fields']).isdisjoint(values))

    def test_sdk_steering_and_displayed_gear_extension(self):
        fixture = json.loads((Path(__file__).resolve().parents[2] /
                              "protocol/fixtures/telemetry-steering-v1.json").read_text())
        data = LAYOUT_V2.pack(2, 2, 2, 0, 12000, *VALUES, *fixture["bridge_extension"])
        status, values = decode_snapshot(data, 12050)
        self.assertEqual(status, "live")
        self.assertEqual({name: values[name] for name in fixture["values"]}, fixture["values"])
        raw_only = LAYOUT_V2.pack(2, 2, 2, 0, 12000, *VALUES, 1.1, 0, .5)
        _, values = decode_snapshot(raw_only, 12050)
        self.assertEqual(values["steering_input"], 0)
        self.assertNotIn("steering_effective", values)
        self.assertNotIn("displayed_gear", values)

    def test_sdk_snapshot_matches_shared_wire_fixture(self):
        status, values = decode_snapshot(snapshot(), 12050)
        self.assertEqual({"type": "telemetry", "version": 1, "status": status, "values": values},
                         FIXTURE["message"])

    def test_unavailable_fields_are_omitted_and_valid_zero_is_retained(self):
        values = VALUES.copy()
        values[0] = 0
        values[2] = 0
        values[3] = float("nan")
        values[5] = float("inf")
        values[12] = 0
        values[18] = 0
        values[22:] = [0, 0, 0]
        status, decoded = decode_snapshot(snapshot(values), 12050)
        self.assertEqual(status, "live")
        self.assertEqual(decoded["speed_mps"], 0)
        self.assertEqual(decoded["gear"], 0)
        self.assertIs(decoded["cruise_on"], False)
        self.assertTrue({"fuel_l", "coolant_c", "trailer_wear", "distance_m", "eta_s",
                         "speed_limit_mps", "cruise_mps"}.isdisjoint(decoded))

    def test_missing_pause_stale_and_game_close_clear_values(self):
        frames = iter([None, (snapshot(), 12050), (snapshot(state=1), 16000),
                       (snapshot(), 16000), (snapshot(sequence=3), 12050), None])
        adapter = TelemetryAdapter(lambda: next(frames))
        self.assertEqual(adapter.sample(), ("unavailable", {}))
        self.assertEqual(adapter.sample()[0], "live")
        self.assertEqual(adapter.sample(), ("paused", {}))
        self.assertEqual(adapter.sample(), ("stale", {}))
        self.assertEqual(adapter.sample(), ("stale", {}))
        self.assertEqual(adapter.sample(), ("closed", {}))
