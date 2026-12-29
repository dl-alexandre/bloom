"""I6, I7, I13. Synthetic checks of the oracle and reducer, without either VM."""
import itertools
import subprocess
import unittest
from unittest.mock import patch

import mailbox_prop as prop


class Mailbox(unittest.TestCase):
    def test_seed_and_literal(self):
        for seed in (0, 42, 2**64 - 1):
            self.assertEqual(prop.literal(prop.generate(seed)), prop.literal(prop.generate(seed)))
        self.assertNotEqual(prop.generate(0), prop.generate(1))
        self.assertEqual(prop.literal([["batch", [3, 2], [1, 2]], ["wake", 3, 4], ["miss"]]),
                         "[{batch,[{3,2,1},{1,2,2}]},{wake,3,4,3},{miss}]")
        for bad in ([["batch"]], [["tag", True]], [["wake", 4, 1]], [["any},halt()."]], [{}]):
            with self.assertRaises(ValueError):
                prop.literal(bad)

    def test_all_merges(self):
        plan = [["batch", [1, 1], [2, 2], [1, 1], [2, 3]]]
        a, b, c, d = [1, 1, 1], [2, 2, 2], [1, 1, 3], [2, 3, 4]
        for order in itertools.permutations([a, b, c, d]):
            rows = [list(order), list(order)]
            if order.index(a) < order.index(c) and order.index(b) < order.index(d):
                prop.check(plan, rows)
            else:
                with self.assertRaisesRegex(prop.Failure, "sender-order"):
                    prop.check(plan, rows)
        for wrong in ([a, b, d], [a, b, a, d], [a, b, c, d, d]):
            with self.assertRaisesRegex(prop.Failure, "delivery"):
                prop.check(plan, [wrong, wrong])

    def test_selection_and_saved_messages(self):
        plan = [["batch", [1, 1], [1, 2], [2, 3]], ["either", 3, 2], ["miss"],
                ["wake", 2, 1], ["tag", 1], ["sender", 2], ["batch", [3, 4]], ["any"]]
        a, b, c, d, e = [1, 1, 1], [1, 2, 2], [2, 3, 3], [2, 1, 4], [3, 4, 5]
        rows = [[a, b, c], [b], [], [[2, 0, 4]], [a], [c], [d, e], [d], [e]]
        prop.check(plan, rows)
        for i, wrong, kind in ((1, [c], "either"), (2, [a], "miss"), (3, [], "wake"),
                               (4, [d], "tag"), (5, [d], "sender"), (6, [e, d], "saved-prefix"),
                               (7, [e], "any"), (8, [], "drain")):
            with self.assertRaisesRegex(prop.Failure, kind):
                prop.check(plan, rows[:i] + [wrong] + rows[i+1:])
        with self.assertRaisesRegex(prop.Failure, "row-count"):
            prop.check(plan, rows[:-1])

    def test_replay(self):
        trace = (b"replay v1 seed=42 external=closed advance=next\nturn=1 pid=2\n"
                 b"advance=1 ns=3000000 next=3000000\nreplay seed=42 turns=1 steps=1 digest=99\n")
        plan = [["miss"]]

        def result(out=b"result [[],[]]\n", err=trace, status=0):
            return subprocess.CompletedProcess([], status, out, err)

        self.assertEqual(prop.replay(result(), result(), 42, plan), [[], []])
        for other in (result(err=trace + b"x"), result(b"result [[]]"), result(status=1)):
            with self.assertRaisesRegex(prop.Failure, "replay-"):
                prop.replay(result(), other, 42, plan)
        for bad, kind in ((result(err=b""), "trace"), (result(err=trace.replace(b"42", b"7")), "trace"),
                          (result(err=trace.replace(b"advance=1", b"x")), "clock"),
                          (result(err=trace.replace(b"digest=99", b"")), "summary"),
                          (result(b"result [[[1,2,3]]]"), "protocol"), (result(status=1), "vm-exit")):
            with self.assertRaisesRegex(prop.Failure, kind):
                prop.replay(bad, bad, 42, plan)

    def test_trial_checks_both_merges(self):
        plan = [["batch", [1, 1], [2, 2]], ["any"]]
        stock = subprocess.CompletedProcess([], 0, b"result [[{1,1,1},{2,2,2}],[{1,1,1}],[{2,2,2}]]", b"")
        vm = subprocess.CompletedProcess([], 0, b"result [[{2,2,2},{1,1,1}],[{2,2,2}],[{1,1,1}]]",
                                         b"replay v1 seed=0 external=closed advance=next\nturn=1\nreplay seed=0 turns=1 steps=0 digest=10\n")
        with patch.object(subprocess, "run", side_effect=[stock, vm, vm]) as run:
            self.assertIsNone(prop.trial(plan, 0, ["vm"], ".", {}))
            self.assertEqual(run.call_count, 3)
            self.assertEqual(run.call_args.kwargs["env"]["BLOOM_REPLAY_SEED"], "0")
        with patch.object(subprocess, "run", return_value=subprocess.CompletedProcess([], 0, b"result [[]]", b"")):
            with self.assertRaisesRegex(SystemExit, "stock: row-count"):
                prop.trial(plan, 0, ["vm"], ".", {})

    def test_reduction_preserves_failure(self):
        # Simulate a receiver preferring the first clause to the first message.
        def fault(plan):
            for batch, op in zip(plan, plan[1:]):
                if batch[0] == "batch" and [1, 1] in batch and [1, 2] in batch and op == ["either", 2, 1]:
                    return prop.Failure("receive-either", "wrong clause")
            return prop.Failure("drain", "different fault")

        plan = [["miss"], ["batch", [2, 3], [1, 1], [1, 2], [1, 4]], ["either", 2, 1], ["any"]]
        small, error = prop.minimize(plan, fault(plan), fault)
        self.assertEqual(small, [["batch", [1, 1], [1, 2]], ["either", 2, 1]])
        self.assertTrue(all(fault(p).kind != error.kind for p in prop.candidates(small)))


if __name__ == "__main__":
    unittest.main()
