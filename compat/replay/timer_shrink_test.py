"""I6 I7 I13. Synthetic reduction and reproduction tests. Never start a VM."""
from contextlib import redirect_stderr, redirect_stdout
from io import StringIO
from subprocess import CompletedProcess, TimeoutExpired
import unittest
from unittest.mock import patch

import timer_prop as prop
import timer_shrink as shrink


class ShrinkTests(unittest.TestCase):
    def test_interleaved_cancellations(self):
        history = {1: ("send", 1, 0), 2: ("start", 2, 0), 3: ("cancel", 1, 0),
                   4: ("read", 1, 0), 5: ("silent", 2, 0), 6: ("acancel", 1, 0),
                   7: ("wait", 1, 0)}

        def fails(h):
            return {1, 2, 4, 5, 7} <= h.keys() and (3 in h) == (6 in h)

        # No contiguous deletion can remove both retries without losing a read.
        self.assertTrue(fails(history))
        for i in history:
            for j in range(i, len(history) + 1):
                self.assertFalse(fails(prop.select(history, history.keys() - set(range(i, j + 1)))))
        self.assertEqual(list(prop.minimize(history, fails)), [1, 2, 4, 5, 7])

    def test_shorten_tie_then_restart_deletions(self):
        history = prop.replay(prop.generate(42), "2,3,4,6,10,12", None)

        def fails(h):
            if not {2, 3, 4, 6, 10} <= h.keys():
                return False
            if h[2][2] > 3 and 12 not in h:
                return False
            model = prop.oracle(list(h.values()), False)
            tick = h[2][2] + 2
            return (h[3][2] == tick - 1 and
                    model.events == [("advance", tick, tick), ("message", tick),
                                     ("message", tick), ("receive", tick)])

        self.assertTrue(fails(history))
        small = prop.minimize(history, fails)
        self.assertEqual(small, {2: ("start", 2, 1), 3: ("abs_start", 3, 2),
                                 4: ("abs_send", 4, 2), 6: ("acancel", 3, 0),
                                 10: ("take", 0, 1)})
        self.assertFalse(any(fails(h) for h in shrink.candidates(small)))

    def test_nonmonotone_delays_and_floor(self):
        h = {2: ("send", 2, 8), 4: ("abs_start", 4, 5), 6: ("wait", 4, 7),
             9: ("sleep", 0, 8), 11: ("take", 0, 4)}
        small = prop.minimize(h, lambda x: x.keys() == h.keys() and x[2][2] in (3, 8))
        self.assertEqual([n for _, _, n in small.values()], [3, 1, 0, 0, 0])

    def test_script_and_drain_reconstructed_from_seed(self):
        for seed in (0, 1, 42, prop.MASK):
            original = prop.generate(seed)
            seen = []

            def fails(h):
                seen.append(tuple(h.items()))
                for k, (op, ref, n) in h.items():
                    self.assertEqual((op, ref), original[k][:2])
                    if ref:
                        self.assertIn(h[ref][0], prop.ARM)
                    self.assertLessEqual(n, original[k][2])
                    self.assertGreaterEqual(n, int(op.startswith("abs_")))
                return {6, 16} <= h.keys()

            small = prop.minimize(original, fails)
            self.assertEqual(small, {3: ("abs_start", 3, 1), 6: ("acancel", 3, 0),
                                     15: ("send", 15, 0), 16: ("wait", 15, 0)})
            order, seen = seen, []
            self.assertEqual(prop.minimize(original, fails), small)
            self.assertEqual(seen, order)
            self.assertEqual(original, prop.generate(seed))
            fields = shrink.replay_fields(original, small)
            self.assertEqual(fields, ("3,6,15,16", "3=1,15=0,16=0"))
            rebuilt = prop.replay(prop.generate(seed), *fields)
            ops = prop.complete(rebuilt)
            self.assertEqual(ops, list(small.values()) + [
                ("sleep", 0, 2), ("read", 3, 0), ("read", 15, 0),
                ("take", 0, 0), ("take", 0, 0)])
            model = prop.oracle(ops, bool(seed % 2))
            self.assertEqual(model.script, "0,1,0,1,0,1" if seed % 2 else "next")
            self.assertEqual(model.observations[-2:], ["{4,{send,15}}", "{4,miss}"])

    def test_strict_replay(self):
        original = prop.generate(42)
        self.assertEqual(prop.replay(original, "-", None), {})
        self.assertEqual(shrink.replay_fields(original, {}), ("-", None))
        for keep in ("", "2,2", "6", "3,2", "3,9999", "2,-1"):
            with self.assertRaises(ValueError):
                prop.replay(original, keep, None)
        for delays in ("", "3", "3=0", "3=8", "3=9", "2=-1", "2=1,", "3=1,2=1",
                       "3=1,3=2", "4=1", "6=0", "03=2,3=1", "3=1\n"):
            with self.subTest(delays=delays), self.assertRaises(ValueError):
                prop.replay(original, "2,3,6", delays)
        for keep in (None, "-"):
            with self.assertRaises(ValueError):
                prop.replay(original, keep, "2=1")
        self.assertEqual(original, prop.generate(42))


class FailureTests(unittest.TestCase):
    def answer(self, history, wrong, value):
        ops = list(history.values())
        model = prop.oracle(ops, False)
        answers = [value if k == wrong else obs
                   for k, obs in zip(history, model.observations, strict=True)]
        trace = (b"replay v1 seed=0 external=closed advance=next\n"
                 b"turn=1 pid=2 budget=34 ns=1000000 reductions=4 runnable=0 digest=9890281785317819570\n"
                 b"replay seed=0 turns=1 pid=2 budget=34 ns=1000000 steps=0 digest=9890281785317819570\n")
        result = CompletedProcess([], 0, ("result [" + ",".join(answers) + "]\n").encode(), trace)
        with self.assertRaises(prop.Failure) as caught:
            prop.check_pair(result, result, 0, ops, model, history)
        return caught.exception

    def test_same_kind_wrong_cancel_or_wrong_value(self):
        original = {1: ("start", 1, 0), 2: ("silent", 1, 0), 3: ("cancel", 1, 0),
                    4: ("cancel", 1, 0), 5: ("read", 1, 0)}
        failure = self.answer(original, 4, "{1,0}")
        other = self.answer(original, 3, "{1,0}")
        self.assertEqual(failure.kind, other.kind)
        self.assertNotEqual(failure.witness, other.witness)

        def check(h):
            if 4 in h:
                return self.answer(h, 4, "{1,0}" if 3 in h else "{1,9}")
            if 3 in h and 2 in h:
                return self.answer(h, 3, "{1,0}")
            return None

        small, options, last = prop.reduce_failure(0, original, original, failure, check)
        self.assertEqual(list(small), [1, 3, 4])
        self.assertEqual(options, "--keep 1,3,4")
        self.assertEqual(last.witness, failure.witness)
        self.assertNotEqual(last.args, failure.args)

    def test_terminal_read_and_drains_have_distinct_locations(self):
        h = {1: ("start", 1, 0), 2: ("send", 2, 0), 3: ("read", 1, 0)}
        read = ("read", 1, 0)
        take = ("take", 0, 0)

        def witness(index, op, output=b",{4,0}]"):
            return prop.answer_witness(h, index, op, "{4,false}", b",", output)

        self.assertNotEqual(witness(2, read), witness(4, read))
        self.assertNotEqual(witness(6, take), witness(7, take))
        self.assertNotEqual(witness(6, take), witness(6, take, b"{4,0}"))

    def test_identical_inputs_must_repeat_both_complete_runs(self):
        def sample(tail):
            return CompletedProcess([], 0, b"unchanged", b"bad header\n" + tail)

        with patch.object(prop, "compile_probe"), patch.object(prop.Path, "write_text"), \
                patch.object(prop.subprocess, "run", side_effect=[
                    sample(b"a"), sample(b"a"), sample(b"b"), sample(b"b")]):
            def check(h):
                return prop.trial("unused", prop.HERE, {}, 0, h)

            first = check({})
            self.assertEqual(first.kind, "header")
            with self.assertRaisesRegex(SystemExit, "did not repeat"):
                prop.reduce_failure(0, {}, {}, first, check)

    def test_hidden_status_difference(self):
        def crash(tail):
            run = CompletedProcess([], 7, b"error " + b"x" * 410 + tail, b"")
            with self.assertRaises(prop.Failure) as caught:
                prop.check_pair(run, run, 0, [], None)
            return caught.exception

        first, second = crash(b"a"), crash(b"b")
        self.assertEqual(first.args, second.args)
        with self.assertRaisesRegex(SystemExit, "did not repeat"):
            prop.reduce_failure(42, {}, {}, first, lambda h: second)

    def test_unstable_candidate_or_final_replay_and_timeout(self):
        h = {1: ("take", 0, 0)}
        failure = prop.Failure("advance", "line 3")
        for changed in (None, prop.Failure("advance", "line 4"), prop.Failure("turn", "line 3")):
            for n in (2, 3):
                replies = iter([failure] * n + [changed])
                with self.assertRaisesRegex(SystemExit, "unstable"):
                    prop.reduce_failure(0, h, h, failure, lambda _: next(replies))

        def timeout(x):
            if not x:
                raise TimeoutExpired("synthetic", 1)
            return failure

        with self.assertRaises(TimeoutExpired):
            prop.reduce_failure(0, h, h, failure, timeout)

    def test_cli_replays_shortened_subset_without_losing_prior_overrides(self):
        def trial(vm, work, env, seed, h):
            runs.append(h)
            if 6 in h and 16 in h and h[16][2] >= 1:
                return prop.Failure("message", "same synthetic event")
            return None

        options = "--seed 42 --keep 3,6,15,16,17 --delays 3=1,16=2"
        for _ in range(2):
            runs = []
            with patch.object(prop, "trial", trial), patch.object(prop, "compile_probe"), \
                    patch.object(prop.tempfile, "TemporaryDirectory") as tmp, \
                    patch.object(prop.sys, "argv", ["timer_prop.py", "unused", *options.split()]), \
                    redirect_stdout(StringIO()), redirect_stderr(StringIO()), \
                    self.assertRaises(SystemExit) as caught:
                tmp.return_value.__enter__.return_value = "."
                prop.main()
            options = str(caught.exception).splitlines()[1].removeprefix("replay with ")
            self.assertEqual(options, "--seed 42 --keep 3,6,15,16 --delays 3=1,15=0,16=1")
            self.assertEqual(runs[-1], prop.replay(prop.generate(42), "3,6,15,16", "3=1,15=0,16=1"))


if __name__ == "__main__":
    unittest.main()
