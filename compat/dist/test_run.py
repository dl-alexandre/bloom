"""A failing server must never supply the last result of a distribution control."""
import tempfile
import unittest
from unittest.mock import patch

import run


class DistributionControlTest(unittest.TestCase):
    control = [
        "node client", "no_connect noconnect", "connect true", "nodes [server]",
        "up ok", "registered ok", "etf server", "pid ok", "disconnect true",
        "node_watch ok", "down disconnect", "after_disconnect []", "auto ok",
    ]

    def test_complete_control(self):
        for case in ("base", "tls"):
            self.assertTrue(run.valid_control(case, self.control))
            self.assertFalse(run.valid_control(case, self.control[:-1]))
            self.assertFalse(run.valid_control(case, self.control[1:] + ["auto ok"]))
            self.assertFalse(run.valid_control(case, self.control[:-1] + ["auto timeout"]))

    def test_server_exit_cannot_replace_a_result(self):
        broken = self.control[1:] + ["server_died 0"]
        self.assertEqual(len(broken), run.CASES["base"])
        for case in ("base", "tls"):
            self.assertFalse(run.valid_control(case, broken))
        with tempfile.TemporaryDirectory() as build, patch.object(run, "run_pair", return_value=broken) as pair:
            with self.assertRaisesRegex(SystemExit, "invalid current distribution control"):
                run.check_aliases(None, build)
            pair.assert_called_once()

    def test_rejection_requires_both_results(self):
        self.assertTrue(run.valid_control("untrusted", ["reject false", "nodes []"]))
        self.assertFalse(run.valid_control("untrusted", ["reject false", "server_died 1"]))


if __name__ == "__main__":
    unittest.main()
