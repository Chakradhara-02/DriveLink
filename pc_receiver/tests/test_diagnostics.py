from time import perf_counter_ns
import unittest

from drivelink_receiver.diagnostics import ReceiverDiagnostics, distribution, frequency


class DiagnosticTests(unittest.TestCase):
    def test_distributions_and_counters_keep_a_bounded_window(self):
        diagnostics = ReceiverDiagnostics(sample_limit=2)
        now = perf_counter_ns()
        for offset in (3000, 2000, 1000):
            diagnostics.observe("accepted", now - offset)
        diagnostics.observe("malformed", now)
        diagnostics.reset("input timeout")
        report = diagnostics.report()
        self.assertEqual(report["packets"], {"accepted": 3, "malformed": 1})
        self.assertEqual(report["processing_us"]["samples"], 2)
        self.assertEqual(report["resets"][0][1], "input timeout")
        self.assertEqual(distribution([1, 2, 3, 4])["p95"], 4)
        self.assertEqual(frequency(61, 1, 1_000_000_001), 60)
        self.assertIsNone(frequency(1, now, now))
