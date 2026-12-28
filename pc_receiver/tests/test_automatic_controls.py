import json
import unittest
from pathlib import Path

from drivelink_receiver.automatic_controls import AutomaticControls
from drivelink_receiver.joystick_profile import JoystickProfile

MAPPING = json.loads((Path(__file__).resolve().parents[2] / "protocol/fixtures/automatic-v1.json").read_text())


class AutomaticControlsTests(unittest.TestCase):
    def test_short_honks_have_separate_minimum_holds_and_can_be_cancelled(self):
        controls = AutomaticControls()
        controls.command("select", "range_drive", 0)
        controls.command("press", "horn", 0)
        controls.command("release", "horn", .001)
        controls.command("press", "horn", .002)
        controls.command("release", "horn", .003)
        self.assertEqual(controls.buttons, {"range_drive", "horn"})
        controls.tick(.08)
        self.assertIn("horn", controls.buttons)
        controls.tick(.11)
        self.assertEqual(controls.buttons, {"range_drive"})
        controls.tick(.17)
        self.assertIn("horn", controls.buttons)
        controls.command("cancel", "horn", .18)
        self.assertEqual(controls.buttons, {"range_drive"})
        controls.command("select", "range_reverse", .20)
        self.assertEqual(controls.buttons, {"range_reverse"})
        controls.reset()
        self.assertEqual(controls.buttons, set())

    def test_pulses_are_parallel_and_queue_is_bounded(self):
        controls = AutomaticControls()
        for _ in range(5):
            self.assertTrue(controls.command("pulse", "camera", 0))
        self.assertFalse(controls.command("pulse", "camera", 0))
        self.assertTrue(controls.command("pulse", "engine", .01))
        self.assertFalse(controls.command("pulse", "gear_up", .01))
        self.assertEqual(controls.buttons, {"camera", "engine"})
        controls.tick(.12)
        self.assertEqual(controls.buttons, set())
        controls.tick(.18)
        self.assertEqual(controls.buttons, {"camera"})

    def test_profile_requires_complete_unique_outputs_and_no_clutch(self):
        profile = JoystickProfile().with_layout(MAPPING)
        self.assertTrue(profile.automatic)
        self.assertIsNone(profile.axes[3].axis)
        self.assertEqual(dict(zip(profile.button_names, profile.buttons)), MAPPING["buttons"])
        for invalid in (
            {**MAPPING, "axes": {**MAPPING["axes"], "clutch": "Rz"}},
            {**MAPPING, "buttons": {**MAPPING["buttons"], "engine": 3}},
            {**MAPPING, "buttons": {**MAPPING["buttons"], "engine": 0}},
        ):
            with self.assertRaises(ValueError):
                JoystickProfile().with_layout(invalid)
