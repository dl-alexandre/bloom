"""Small synthetic checks of the timer oracle, checker and reducer. No VM needed."""
from subprocess import CompletedProcess
import unittest

import timer_prop as prop


class TimerTests(unittest.TestCase):
    def test_cancel_and_tie(self):
        ops = [("send", 1, 4), ("start", 2, 1), ("abs_start", 3, 5),
               ("sleep", 0, 0), ("acancel", 2, 0), ("read", 2, 0),
               ("sleep", 0, 3), ("aread", 1, 0), ("take", 0, 1),
               ("take", 0, 0), ("cancel", 3, 0)]
        m = prop.oracle(ops, False)
        self.assertEqual(m.observations[3:], [
            "{1,slept}", "{1,1}", "{1,false}", "{5,slept}", "{5,0}",
            "{6,{send,1}}", "{6,{start,3}}", "{6,false}"])
        self.assertEqual(m.events, [
            ("advance", 5, 5), ("receive", 5), ("advance", 6, 6),
            ("message", 6), ("message", 6)])

    def test_selective_and_replaced_wait(self):
        ops = [("send", 1, 0), ("start", 2, 1), ("wait", 2, 4),
               ("sleep", 0, 5), ("take", 0, 0)]
        m = prop.oracle(ops, False)
        self.assertEqual(m.observations[-3:], ["{3,{start,2}}", "{9,slept}", "{9,{send,1}}"])
        self.assertEqual(m.events, [
            ("advance", 2, 2), ("message", 2), ("advance", 3, 3),
            ("message", 3), ("advance", 9, 9), ("receive", 9)])
        staged = prop.oracle(ops, True)
        self.assertEqual(staged.observations, m.observations)
        self.assertEqual(staged.script, ",".join(["0", "1"] * 8))
        self.assertEqual(staged.events[-3:], [("advance", 8, 9), ("advance", 9, 9), ("receive", 9)])

    def test_reduction_keeps_dependencies_and_ids(self):
        history = prop.generate(42)
        self.assertEqual(history, prop.generate(42))
        calls = []

        def fails(h):
            calls.append(h)
            for op, ref, _ in h.values():
                if ref:
                    self.assertIn(h[ref][0], prop.ARM)
            return 6 in h and 16 in h

        small = prop.minimize(history, fails)
        self.assertEqual(list(small), [3, 6, 15, 16])
        for k in small:
            candidate = prop.select(small, small.keys() - {k})
            self.assertIn(candidate, calls)
            self.assertFalse(fails(candidate))
        self.assertEqual(prop.minimize(history, lambda h: True), {})

    def test_rejects_corruption_even_when_repeated(self):
        ops = [("start", 1, 1), ("wait", 1, 1)]
        m = prop.oracle(ops, False)
        output = b"result [{1,armed},{3,{start,1}}]\n"
        trace = (
            b"replay v1 seed=0 external=closed advance=next\n"
            b"turn=1 pid=2 budget=34 ns=1000000 reductions=4 runnable=0 digest=9890281785317819570\n"
            b"advance=1 ns=3000000 next=3000000\n"
            b"expire=message pid=2 ns=3000000\n"
            b"expire=receive pid=2 ns=3000000\n"
            b"turn=2 pid=2 budget=28 ns=3000000 reductions=7 runnable=0 digest=5641755850938364479\n"
            b"replay seed=0 turns=2 pid=2 budget=28 ns=3000000 steps=1 digest=5641755850938364479\n")

        def sample(out=output, data=trace, status=0):
            return CompletedProcess([], status, out, data)

        good = sample()
        prop.check_pair(good, good, 0, ops, m)
        stepped = (trace.replace(b"seed=0", b"seed=1")
                   .replace(b"advance=next", b"advance=0,1,0,1")
                   .replace(b"advance=1 ns=3000000", b"advance=1 ns=1000000 next=3000000\n"
                            b"advance=2 ns=2000000 next=3000000\n"
                            b"advance=3 ns=2000000 next=3000000\n"
                            b"advance=4 ns=3000000")
                   .replace(b"steps=1", b"steps=4")
                   .replace(b"budget=28", b"budget=20").replace(b"budget=34", b"budget=28")
                   .replace(b"9890281785317819570", b"12746409995164650983")
                   .replace(b"5641755850938364479", b"15175613679868045472"))
        prop.check_pair(sample(data=stepped), sample(data=stepped), 1, ops, prop.oracle(ops, True))
        for bad in [sample(status=1), sample(out=output + b"\n"),
                    sample(out=output.replace(b"start,1", b"start,2")),
                    sample(data=trace.replace(b"next=3000000", b"next=2000000")),
                    sample(data=trace.replace(b"expire=message", b"expire=receive")),
                    sample(data=trace.replace(b"expire=receive", b"expire=receive pid=2 ns=3000000\nexpire=receive")),
                    sample(data=trace.replace(b"pid=2", b"pid=3", 1)),
                    sample(data=trace.replace(b"turn=2", b"turn=3")),
                    sample(data=trace.replace(b"steps=1", b"steps=0")),
                    sample(data=trace.replace(b"external=closed", b"external=live")),
                    sample(data=trace.split(b"replay seed=")[0]), sample(data=trace + b"extra\n")]:
            with self.assertRaises(prop.Failure):
                prop.check_pair(bad, bad, 0, ops, m)
            with self.assertRaisesRegex(prop.Failure, "replay"):
                prop.check_pair(good, bad, 0, ops, m)


if __name__ == "__main__":
    unittest.main()
