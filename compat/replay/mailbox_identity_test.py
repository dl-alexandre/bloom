"""I6, I7, I13. Equal sends, receive positions and literal replay. Python only."""
from contextlib import nullcontext, redirect_stderr
import hashlib
import io
import json
from pathlib import Path
import shlex
import subprocess
import sys
import unittest
from unittest.mock import patch

import mailbox_prop as prop
import mailbox_shrink as shrink


SEED, BUDGET = 2**64 - 1, 19
VM = "/synthetic/mailbox vm"


def history(n, split, shared):
    pair, take = [3, 4], ["any"]
    batch = ["batch", *([pair] * n)]
    batches = [batch] if not split else [batch[:split+1], ["batch", *batch[split+1:]]]
    plan = [["wake", 1, 2], take, *batches, *([take] * n)]
    # A JSON reader allocates new lists for every occurrence.
    return plan if shared else json.loads(json.dumps(plan))


def observations(plan, mode):
    # Independent of numbered(), literal(), check() and the reducer. Only
    # one sender per batch, so the sequence of deliveries is unambiguous.
    serial, queue, rows, ops = 0, [], [], []
    for name, *args in plan:
        if name == "wake":
            serial += 1
            queue.append([*args, serial])
            rows.append([[args[0], 0, serial]])
            ops.append("{wake,%d,%d,%d}" % (*args, serial))
        elif name == "batch":
            sends = []
            for sender, tag in args:
                serial += 1
                queue.append([sender, tag, serial])
                sends.append("{%d,%d,%d}" % (sender, tag, serial))
            rows.append(queue.copy())
            ops.append("{batch,[" + ",".join(sends) + "]}")
        elif name == "any":
            ops.append("{any}")
            if not queue:
                rows.append([])
                continue
            same = len(queue) == 2 and queue[0][:2] == queue[1][:2]
            hit = queue.pop(1 if same and mode == "younger" else 0)
            if same and mode == "stale":
                hit = [*hit[:2], hit[2] - 1]  # already received
            rows.append([hit])
        else:
            raise AssertionError(name)
    return rows + [queue], "[" + ",".join(ops) + "]"


def trial(plan):
    try:
        prop.check(plan, observations(plan, "younger")[0])
    except prop.Failure as error:
        return error


def response(case, mode):
    rows, literal = observations(case, mode)
    wire = ["[" + ",".join("{%d,%d,%d}" % tuple(m) for m in row) + "]" for row in rows]
    output = ("result [" + ",".join(wire) + "]\n").encode()
    advances = ["advance=1", "advance=2"] if case[0][0] == "wake" else []
    trace = [f"replay v1 seed={SEED} external=closed advance=next", "turn=1", *advances,
             f"replay seed={SEED} turns=1 steps={len(advances)} digest=1"]
    return subprocess.CompletedProcess([], 0, output, "\n".join(trace).encode()), literal


class Identity(unittest.TestCase):
    def replay(self, line, case, diagnostic, stale_error=None):
        # Exercise the real CLI parser, trial, literal, wire decoder, replay
        # and check. Substitute only setup, temporary storage and process I/O.
        data = json.dumps([case, SEED, BUDGET, "receive-any", diagnostic], separators=(",", ":"))
        argv = shlex.split(line)
        self.assertEqual(argv, [sys.executable, str(Path(shrink.__file__).resolve()), VM,
                                "--seed", str(SEED), "--budget", str(BUDGET),
                                "--case", json.dumps(case, separators=(",", ":")),
                                "--expect", hashlib.sha256(data.encode()).hexdigest()])
        stock, literal = response(case, "fifo")
        vm, _ = response(case, "stale" if stale_error else "younger")
        log = io.StringIO()
        with patch.object(sys, "argv", argv[1:]), \
                patch.object(shrink.tempfile, "TemporaryDirectory", return_value=nullcontext(".")), \
                patch.object(prop, "setup", return_value=[]), \
                patch.object(subprocess, "Popen", side_effect=AssertionError), \
                patch.object(subprocess, "run", side_effect=[stock, vm, vm] * 2) as run, \
                redirect_stderr(log), self.assertRaises(SystemExit) as status:
            shrink.main()
        calls = run.call_args_list
        self.assertEqual(len(calls), 3 if stale_error else 6)
        for i, call in enumerate(calls):
            if i % 3 == 0:
                self.assertIn("{d,'PLAN'," + literal + "}", call.args[0][-1])
            else:
                self.assertEqual(list(map(str, call.args[0])),
                                 [VM, "--budget", str(BUDGET), "mailbox_prop", "run"])
                self.assertEqual(call.kwargs["env"]["BLOOM_REPLAY_SEED"], str(SEED))
        if stale_error:
            self.assertEqual(status.exception.code, "recorded failure differs, got " + stale_error)
            self.assertEqual(log.getvalue(), "")
        else:
            self.assertEqual(status.exception.code, 1)
            self.assertEqual(log.getvalue().splitlines(), ["reproduced " + diagnostic, line])

    def test_equal_sends(self):
        for n in range(3, 7):
            for split in range(n):
                for shared in (False, True):
                    with self.subTest(n=n, split=split, shared=shared):
                        self.exercise(n, split, shared)

    def exercise(self, n, split, shared):
        plan = history(n, split, shared)
        distinct = history(n, split, False)
        # Before and after the penultimate take, removing one take yields
        # identical JSON. Only the latter edit keeps the fault on that take.
        target = len(plan) - 2
        if not shared:
            positions = [pos for case, pos in shrink.located_candidates(distinct, target)
                         if case == distinct[:-1]]
            self.assertCountEqual(positions, [target - 1, target])
        reduced = [["batch", *([[1, 1]] * n)], *([["any"]] * (n - 1))]
        deleted, _ = prop.minimize(plan, trial(plan), trial)
        self.assertEqual(deleted, distinct[2:-1])
        log = io.StringIO()
        with redirect_stderr(log), self.assertRaises(SystemExit) as status:
            shrink.run(plan, VM, SEED, BUDGET, trial)
        self.assertEqual(status.exception.code, 1)
        self.assertEqual(plan, distinct)
        original, first, minimized, last = log.getvalue().splitlines()
        for case, label, report, line, sender, tag, younger in (
                (distinct, "original", original, first, 3, 4, n + 1),
                (reduced, "minimized", minimized, last, 1, 1, n)):
            step = target + 1 if label == "original" else n
            prefix = f"receive-any: step {step} ['any'] expected [[{sender}, {tag}, {younger-1}]], got "
            error = prefix + f"[[{sender}, {tag}, {younger}]]"
            stale = prefix + f"[[{sender}, {tag}, {younger-2}]]"
            self.assertEqual(report, label + " " + error)
            self.replay(line, case, error)
            self.replay(line, case, error, stale)


if __name__ == "__main__":
    unittest.main()
