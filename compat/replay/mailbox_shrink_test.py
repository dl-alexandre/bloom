"""I6, I7, I13. Synthetic interleavings, reducer and replay checks. No VM."""
from contextlib import nullcontext, redirect_stderr
from copy import deepcopy
import io
import itertools
import json
import os
import shlex
import subprocess
import sys
import unittest
from unittest.mock import patch

import mailbox_prop as prop
import mailbox_shrink as shrink


class Interleavings(unittest.TestCase):
    def test_selective(self):
        for seed in (0, 42, prop.LIMIT - 1):
            plan = shrink.selective(seed)
            self.assertEqual(plan, shrink.selective(seed))
            numbered = list(prop.numbered(plan))
            x, y, b = numbered[0][1]
            wake = numbered[3][1]
            u, s, t = numbered[5][1]
            # Explicitly list every FIFO merge at barrier one. At barrier
            # two there is one send per worker. Expected rows depend on both.
            for first in ([x, y, b], [x, b, y], [y, x, b]):
                left, right = [m for m in first if m != b]
                for p, q, r in itertools.permutations([u, s, t]):
                    saved = [left, right, wake]
                    rows = [first, [], [], [[wake[0], 0, 4]], [b], saved + [p, q, r],
                            [p], [wake], [left], [q], [right], [r]]
                    prop.check(plan, rows)
                    for i, wrong, kind in (
                        (0, [b, x, y], "sender-order"), (1, [x], "receive-tag"),
                        (2, [left], "receive-miss"), (3, [wake], "receive-wake"),
                        (4, [], "receive-either"), (5, [right, left, wake, p, q, r], "saved-prefix"),
                        (5, saved + [p, p, r], "delivery"), (6, [q], "receive-either"),
                        (7, [u], "receive-sender"), (8, [right], "receive-tag"),
                        (9, [r], "receive-either"), (10, [r], "receive-any"), (11, [r, r], "drain"),
                    ):
                        with self.assertRaises(prop.Failure) as failure:
                            prop.check(plan, rows[:i] + [wrong] + rows[i+1:])
                        self.assertEqual(failure.exception.kind, kind)


def fault(plan):
    """Prefer the first clause to the oldest message, or fail by missing."""
    queue, rows = [], []
    for name, args in prop.numbered(plan):
        if name == "batch":
            queue.extend(args)
            rows.append(queue.copy())
        elif name == "either":
            if (len(queue) == 2 and queue[0][0] == queue[1][0] and args[0] != args[1]
                    and [m[1] for m in queue] == args[::-1]):
                rows.append([queue[1]])
            else:
                rows.append([])
        else:
            rows.append([])
    try:
        prop.check(plan, rows + [queue])
    except prop.Failure as error:
        return error


class Shrinking(unittest.TestCase):
    def test_local_minimum_and_wrong_symptom(self):
        plan = [["miss"], ["batch", [3, 4]], ["batch", [3, 3]], ["either", 3, 4], ["any"]]
        original = deepcopy(plan)
        # Removing a send also produces receive-either, by missing a match.
        miss = [plan[1], plan[3]]
        self.assertEqual(fault(plan).kind, fault(miss).kind)
        wanted = shrink.signature(plan, fault(plan))
        self.assertNotEqual(wanted, shrink.signature(miss, fault(miss)))
        small, error = shrink.minimize(plan, fault(plan), fault)
        self.assertEqual(plan, original)
        self.assertEqual(small, [["batch", [1, 1], [1, 2]], ["either", 2, 1]])
        self.assertEqual(shrink.signature(small, error), wanted)
        for case in shrink.candidates(small):
            other = fault(case)
            if other:
                self.assertNotEqual(shrink.signature(case, other), wanted)

    def test_identity_vs_clause(self):
        plan = [["batch", [1, 1], [1, 1], [1, 2]], ["either", 2, 1]]
        queue = list(prop.numbered(plan))[0][1]

        def key(row):
            with self.assertRaises(prop.Failure) as failure:
                prop.check(plan, [queue, row, []])
            return shrink.signature(plan, failure.exception)

        self.assertEqual(len({key([queue[1]]), key([queue[2]]), key([]), key(queue)}), 4)

    def test_strict_progress_and_domains(self):
        def rank(plan):
            return len(plan), sum(v for op in plan for _, v in shrink.fields(op))

        plan = [["batch", [3, 3], [3, 3]], ["wake", 3, 3], ["sender", 3], ["either", 3, 5]]
        for history in (plan, shrink.selective(42), prop.generate(0), []):
            snapshot = deepcopy(history)
            cases = list(shrink.candidates(history))
            self.assertEqual(history, snapshot)
            self.assertEqual(cases, list(shrink.candidates(history)))
            self.assertEqual(len(cases), len(set(map(prop.literal, cases))))
            for case in cases:
                self.assertLess(rank(prop.validate(case)), rank(history))
        cases = list(shrink.candidates(plan))
        self.assertIn([["batch", [1, 3], [1, 3]], ["wake", 1, 3], ["sender", 1], plan[3]], cases)
        self.assertIn([["batch", [3, 1], [3, 1]], ["wake", 3, 1], plan[2], ["either", 1, 5]], cases)
        self.assertIn([["batch", [3, 3], [3, 1]], *plan[1:]], cases)
        for op in (["any"], ["tag", 3], ["tag", 5]):
            self.assertIn([*plan[:-1], op], cases)
        for n in (31, 32):
            pairs = [[1, 1]] * n
            cases = list(shrink.candidates([["batch", *pairs], ["batch", [1, 2]]]))
            self.assertEqual([["batch", *pairs, [1, 2]]] in cases, n == 31)

    def test_restart_after_simplification(self):
        error = prop.Failure("drain", "unexpected")

        def test(plan):
            if plan in ([["miss"], ["sender", 3]], [["miss"], ["any"]], [["any"]]):
                return error

        small, _ = shrink.minimize([["miss"], ["sender", 3]], error, test)
        self.assertEqual(small, [["any"]])

    def test_instability_aborts_at_each_stage(self):
        a = prop.Failure("drain", "first")
        b = prop.Failure("drain", "second")
        for trials in ([None], [b], [a, a, b], [a, a, a, None], [a, None, b]):
            with self.assertRaisesRegex(SystemExit, "did not repeat exactly"):
                results = iter(trials)
                shrink.minimize([["any"]], a, lambda _: next(results))


class Reproduction(unittest.TestCase):
    def test_commands_round_trip(self):
        plan = [["batch", [3, 4], [3, 3]], ["either", 3, 4]]
        log = io.StringIO()
        with redirect_stderr(log), self.assertRaises(SystemExit) as status:
            shrink.run(plan, "/test path/vm'cli", prop.LIMIT - 1, 1, fault)
        self.assertEqual(status.exception.code, 1)
        original, first, minimized, last = log.getvalue().splitlines()
        self.assertTrue(original.startswith("original receive-either"))
        self.assertTrue(minimized.startswith("minimized receive-either"))
        for line, case in ((first, plan), (last, [["batch", [1, 1], [1, 2]], ["either", 2, 1]])):
            _, *argv = shlex.split(line)
            self.assertEqual(json.loads(argv[argv.index("--case") + 1]), case)
            log = io.StringIO()
            with patch.object(sys, "argv", argv), patch.dict(os.environ, {}, clear=True), \
                    patch.object(shrink.tempfile, "TemporaryDirectory", return_value=nullcontext(".")), \
                    patch.object(prop, "setup", return_value=[]), \
                    patch.object(prop, "trial", return_value=fault(case)) as trial, \
                    patch.object(prop, "generate", side_effect=AssertionError), \
                    patch.object(shrink, "minimize", side_effect=AssertionError), \
                    redirect_stderr(log), self.assertRaises(SystemExit) as status:
                shrink.main()
            self.assertEqual(status.exception.code, 1)
            self.assertTrue(log.getvalue().startswith("reproduced receive-either"))
            self.assertEqual(trial.call_count, 2)
            for call in trial.call_args_list:
                given, seed, command, _, env = call.args
                self.assertEqual((given, seed), (case, prop.LIMIT - 1))
                self.assertEqual(str(command[0]), "/test path/vm'cli")
                self.assertEqual(command[1:3], ["--budget", "1"])
                self.assertEqual(env["BLOOM_JIT"], "off")

    def test_reject_bad_reproducer_before_setup(self):
        for options in (["--expect", "0" * 64], ["--case", "[]", "--expect", "0" * 63],
                        ["--case", "[]", "--count", "2"], ["--case", "[]", "--selective"],
                        ["--seed", str(prop.LIMIT)], ["--seed", str(prop.LIMIT - 1), "--count", "2"],
                        ["--case", '[["tag",false]]'], ["--budget", "0"]):
            with patch.object(sys, "argv", ["test", "vm", *options]), \
                    patch.object(prop, "setup", side_effect=AssertionError), \
                    redirect_stderr(io.StringIO()), self.assertRaises(SystemExit) as status:
                shrink.main()
            self.assertEqual(status.exception.code, 2)

    def test_changed_input_or_diagnostic(self):
        error = prop.Failure("drain", "first")
        digest = shrink.fingerprint([], 42, 37, error)
        for plan, seed, budget, result in (([], 42, 37, None), ([], 42, 37, prop.Failure("drain", "second")),
                                           ([], 43, 37, error), ([], 42, 1, error), ([["miss"]], 42, 37, error)):
            with self.assertRaisesRegex(SystemExit, "recorded failure differs"):
                shrink.run(plan, "vm", seed, budget, lambda _: result, digest)

    def test_interrupted_candidate(self):
        error = prop.Failure("drain", "first")
        for stop in (SystemExit("stock failed"), subprocess.TimeoutExpired("test", 30), OSError()):
            log = io.StringIO()

            def test(case):
                if not case:
                    raise stop
                return error

            with redirect_stderr(log), self.assertRaises(type(stop)):
                shrink.run([["any"]], "vm", 0, 37, test)
            lines = log.getvalue().splitlines()
            self.assertTrue(lines[0].startswith("original"))
            self.assertTrue(lines[2].startswith("trial interrupted"))
            self.assertIn("--expect", lines[1])
            self.assertNotIn("--expect", lines[3])
            self.assertEqual(shlex.split(lines[3])[-1], "[]")
            self.assertNotIn("minimized", log.getvalue())


if __name__ == "__main__":
    unittest.main()
