"""Synthetic records only. These checks never start a VM."""
import unittest
from unittest.mock import patch

import peer_schedule as peer


def fixture(case):
    function, steps, expected = peer.CASES[case]
    trace = [f"replay v1 seed=0 external=closed advance={steps or 'next'}",
             "turn=1 pid=7 budget=3 ns=1000000 reductions=3 runnable=0 digest=47"]
    if steps == "1,1":
        trace.extend(["advance=1 ns=2000000 next=2000000", "expire=message pid=8 ns=2000000",
                      "advance=2 ns=3000000 next=3000000", "expire=message pid=7 ns=3000000"])
    if steps == "2":
        trace.extend(["advance=1 ns=3000000 next=2000000", "expire=message pid=8 ns=3000000",
                      "expire=message pid=7 ns=3000000"])
    n = {None: 0, "2": 1, "1,1": 2}[steps]
    trace.append(f"replay seed=0 turns=1 pid=7 budget=3 ns=1000000 steps={n} digest=47")
    failed = case in ("strict", "unfiltered")
    output = "error {" + expected + ",[]}" if failed else "result " + expected
    return dict(case=case, function=function, steps=steps, seed=0, budget=37,
                trace=trace, status=int(failed), output=output)


class PeerChecks(unittest.TestCase):
    def test_modeled_windows(self):
        for case in peer.CASES:
            with self.subTest(case=case):
                self.assertEqual(peer.check(fixture(case)), peer.CASES[case][2])
        record = fixture("unfiltered")
        self.assertEqual(peer.check(dict(record, status=0, output="result ok")), "current")

    def test_no_unexpected_success_or_reordered_data(self):
        for case in ("direct", "poll", "late_direct", "late_poll", "strict"):
            with self.subTest(case=case), self.assertRaises(ValueError):
                peer.check(dict(fixture(case), status=0, output="result {ok,closed,data}"))

    def test_wrong_failure_is_a_failure(self):
        for output in ("stuck", "error {other,[stale_close]}", "error stale_close_extra"):
            with self.subTest(output=output), self.assertRaises(ValueError):
                peer.check(dict(fixture("unfiltered"), output=output))
        with self.assertRaises(ValueError):
            peer.check(dict(fixture("strict"), status=0, output="result ok"))

    def test_missing_delivery_bad_clock_or_wrong_seed(self):
        for i in (0, 1, 2, 3, -1):
            record = fixture("late_direct")
            record["trace"][i] += "0"
            if i == 1 or i == -1:
                del record["trace"][i]
            with self.subTest(i=i), self.assertRaises(ValueError):
                peer.check(record)

    def test_trace_and_verdict_diverge_independently(self):
        a = fixture("poll")
        b = fixture("poll")
        b["trace"][1] += "0"
        with self.assertRaisesRegex(ValueError, "trace line 2"):
            peer.compare(a, b)
        with self.assertRaisesRegex(ValueError, "result or inputs"):
            peer.compare(a, dict(a, status=1))

    @patch("peer_schedule.subprocess.run")
    def test_command_opts_into_closed_inputs(self, run):
        run.return_value.stdout = run.return_value.stderr = ""
        run.return_value.returncode = 0
        peer.observe("vm", "work", {"BLEAM_JIT": "off"}, [], "late_poll", 42)
        options = run.call_args.kwargs["env"]
        self.assertEqual(options, dict(BLEAM_JIT="off", BLEAM_REPLAY_SEED="42",
                                       BLEAM_REPLAY_TRACE="1", BLEAM_REPLAY_EXTERNAL="closed",
                                       BLEAM_ADVANCE_MS="2"))
        self.assertEqual(run.call_args.args[0][-2:], ["peer_schedule", "poll"])


if __name__ == "__main__":
    unittest.main()
