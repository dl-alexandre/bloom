#!/usr/bin/env python3
"""I6 I7 I13. Compare closed VM timer histories with a logical clock and mailbox."""
import argparse
from dataclasses import dataclass
from itertools import zip_longest
import os
from pathlib import Path
from random import Random
import re
import subprocess
import sys
import tempfile

if __package__:
    from .timer_shrink import minimize, replay, replay_fields, select
else:
    from timer_shrink import minimize, replay, replay_fields, select

HERE = Path(__file__).resolve().parent
ARM = ("send", "start", "abs_send", "abs_start")
MASK = (1 << 64) - 1
MS = 1_000_000
BUDGET = 37


def generate(seed):
    rng = Random(seed)
    history = []

    def add(op, ref=0, n=0):
        # Timer identity is the original operation number, even after shrinking.
        if op in ARM:
            ref = len(history) + 1
        history.append((op, ref, n))
        return ref

    # A cancelled head, a cancelled member of a tie and both forms of delivery
    # at the receive deadline. Check FIFO without selective matching.
    d = rng.randint(2, 7)
    head = add("send", n=0)
    first = add("start", n=d)
    middle = add("abs_start", n=d + 1)
    last = add("abs_send", n=d + 1)
    add("aread", middle)
    add("acancel", middle)
    add("cancel", head)
    add("cancel", middle)
    add("read", head)
    add("take", n=d)
    add("cancel", last)
    add("take")
    add("read", first)

    # Skip a message, match early, then arm a new receive ending either at
    # the old deadline or later. The saved message must still be first.
    early = rng.randint(1, 4)
    gap = rng.randint(2, 5)
    add("start", n=0)
    target = add("send", n=early)
    add("wait", target, early + gap)
    add("sleep", n=gap - 1 + rng.choice((0, 3)))
    add("take")

    # Occasionally cross the queue's compaction threshold before sleeping.
    if seed % 16 == 15:
        for _ in range(68):
            i = add(rng.choice(ARM), n=rng.randint(1, 6))
            if rng.randrange(3):
                add("silent", i)
        add("sleep", n=7)

    # Mix fresh and old references, zero waits, partial elapsed times, and
    # reads/cancels on both sides of expiry. Keep deadlines close for ties.
    ids = [i for op, i, _ in history if op in ARM]
    for _ in range(36):
        op = rng.choice(ARM * 2 + ("read", "cancel", "aread", "acancel", "silent",
                                   "take", "take", "sleep", "wait", "wait"))
        if op in ARM:
            ids.append(add(op, n=rng.randint(int(op.startswith("abs_")), 8)))
        elif op in ("take", "sleep"):
            add(op, n=rng.randrange(6))
        else:
            add(op, rng.choice(ids[-6:]), rng.randrange(6) if op == "wait" else 0)
    return dict(enumerate(history, 1))


def complete(history):
    # Outwait even a withdrawn receive, then inspect every reference and
    # exhaust the mailbox. The Erlang fixture also rejects any extra message.
    ops = list(history.values())
    ids = [i for op, i, _ in ops if op in ARM]
    horizon = 1 + max((n for _, _, n in ops), default=0)
    return ops + [("sleep", 0, horizon)] + [("read", i, 0) for i in ids] + [
        ("take", 0, 0) for _ in ids]


@dataclass
class Expected:
    observations: list
    events: list
    script: str


def oracle(ops, scripted):
    # Absolute deadlines are offsets from the observation at arm time.
    # Relative times exclude the millisecond already in progress. Keep only
    # live timers in insertion order. A receive exists just for one operation.
    now = 1
    pending = {}
    mailbox = []
    observations = []
    events = []
    for op, i, n in ops:
        if op in ARM:
            at = now + n + (not op.startswith("abs_"))
            pending[i] = (at, op.removeprefix("abs_"))
            answer = "armed"
        elif op in ("read", "aread", "cancel", "acancel", "silent"):
            answer = str(pending[i][0] - now - 1) if i in pending else "false"
            if op in ("cancel", "acancel", "silent"):
                pending.pop(i, None)
            if op == "silent":
                answer = "ok"
        else:
            assert op in ("take", "wait", "sleep")
            until = now + n + 1 if n else now
            while True:
                found = next((j for j, (_, ref) in enumerate(mailbox)
                              if op == "take" or (op == "wait" and ref == i)), None)
                if found is not None:
                    kind, ref = mailbox.pop(found)
                    answer = f"{{{kind},{ref}}}"
                    break
                if now == until:
                    answer = "slept" if op == "sleep" else "miss"
                    break
                due = min([until] + [at for at, _ in pending.values()])
                if scripted:
                    events.append(("advance", now, due))
                    now += 1
                else:
                    now = due
                events.append(("advance", now, due))
                for ref, (at, kind) in list(pending.items()):
                    if at == now:
                        del pending[ref]
                        mailbox.append((kind, ref))
                        events.append(("message", now))
                if now == until:
                    events.append(("receive", now))
        observations.append(f"{{{now},{answer}}}")
    script = ",".join(["0", "1"] * (now - 1)) if scripted else "next"
    return Expected(observations, events, script)


class Failure(Exception):
    def __init__(self, kind, detail, witness=None):
        super().__init__(f"{kind}: {detail}")
        self.kind = kind
        self.witness = (kind, detail if witness is None else witness)
        self.runs = None


TURN = re.compile(rb"turn=([0-9]+) pid=([0-9]+) budget=([0-9]+) ns=([0-9]+) "
                  rb"reductions=([0-9]+) runnable=([0-9]+) digest=([0-9]+)")


def budget_at(seed, turn):
    # Replay v1 uses SplitMix64. This guest never passes a turn to a port.
    x = (seed + turn * 0x9e3779b97f4a7c15) & MASK
    x = ((x ^ (x >> 30)) * 0xbf58476d1ce4e5b9) & MASK
    x = ((x ^ (x >> 27)) * 0x94d049bb133111eb) & MASK
    return 1 + (x ^ (x >> 31)) % BUDGET


def check_trace(data, seed, model):
    # Consume the complete v1 stream. Between batches of simultaneous
    # expirations the guest must run. Partial clock steps cannot run it.
    lines = iter(data.split(b"\n"))
    line = next(lines)
    number = 1

    def expect(kind, text):
        nonlocal line, number
        if line != text.encode():
            raise Failure(kind, f"line {number} expected {text!r}, got {line!r}")
        line = next(lines, None)
        number += 1

    expect("header", f"replay v1 seed={seed} external=closed advance={model.script}")
    now = MS
    turns = steps = reductions = digest = pid = budget = 0
    needs_turn = True
    for event in [*model.events, ("end",)]:
        kind = event[0]
        if needs_turn and kind in ("advance", "end"):
            before = turns
            ready = 0
            sleeper = pid
            while line and (match := TURN.fullmatch(line)):
                turn, pid, budget, ns, used, ready, reported = map(int, match.groups())
                turns += 1
                if (turn != turns or ns != now or used < reductions or
                        budget != budget_at(seed, turns) or not 0 < pid <= MASK or
                        (steps and pid != sleeper)):
                    raise Failure("turn", f"invalid turn on line {number}: {line!r}")
                reductions = used
                for value in (pid, budget, ns, used, ready):
                    word = ((digest ^ value) * 0x9e3779b97f4a7c15) & MASK
                    digest = ((word << 29) | (word >> 35)) & MASK
                if digest != reported:
                    raise Failure("digest", f"line {number} expected {digest}, got {reported}")
                line = next(lines, None)
                number += 1
            if turns == before:
                raise Failure("missing turn", f"line {number} got {line!r}")
            if kind == "advance" and ready:
                raise Failure("advanced with runnable work", f"line {number}", (number, ready))
        if kind == "advance":
            _, tick, due = event
            steps += 1
            now = tick * MS
            expect(kind, f"advance={steps} ns={now} next={due * MS}")
            needs_turn = False
        elif kind == "end":
            expect("summary", f"replay seed={seed} turns={turns} pid={pid} budget={budget} "
                   f"ns={now} steps={steps} digest={digest}")
        else:
            expect(kind, f"expire={kind} pid={pid} ns={event[1] * MS}")
            needs_turn = True
    if line != b"" or next(lines, None) is not None:
        raise Failure("trace suffix", f"line {number} got {line!r}",
                      (number, data.split(b"\n")[number - 1:]))


# Identify just the wrong observation so a change to a later answer cannot
# mask a reduction. Keep the whole remainder for unrecognized output.
OBS = re.compile(rb"\{[0-9]+,(?:[a-z]+|[0-9]+|\{(?:send|start),[0-9]+\})\}(?=,|\])")


def answer_witness(history, index, op, expected, prefix, output):
    if history is None:
        location = index
    elif index < len(history):
        location = list(history)[index]
    elif op[0] == "take":
        arms = sum(step[0] in ARM for step in history.values())
        location = ("drain", index - len(history) - 1 - arms)
    else:
        location = "terminal"
    match = OBS.match(output, len(prefix)) if output.startswith(prefix) else None
    return location, op, expected, match[0] if match else ("malformed", output)


def check_pair(a, b, seed, ops, model, history=None):
    if a.returncode != b.returncode:
        raise Failure("replay status", f"{a.returncode} vs {b.returncode}")
    for name in ("stderr", "stdout"):
        for i, (x, y) in enumerate(zip_longest(getattr(a, name).split(b"\n"),
                                               getattr(b, name).split(b"\n")), 1):
            if x != y:
                raise Failure(f"replay {name}", f"line {i}: {x!r} vs {y!r}")
    if a.returncode:
        reason = a.stdout.split(b" ", 1)[0][:40]
        raise Failure(f"status {a.returncode} {reason!r}", f"{a.stdout[:400]!r} {a.stderr[-400:]!r}",
                      (a.stdout, a.stderr))
    check_trace(a.stderr, seed, model)
    # The VM prints compact Erlang terms. Match each complete observation,
    # including the clock, the tag of the delivered message and its identity.
    pos = 0
    for index, (op, obs) in enumerate(zip(ops, model.observations, strict=True)):
        prefix = b"result [" if not pos else b","
        part = prefix + obs.encode()
        if not a.stdout.startswith(part, pos):
            raise Failure(f"answer {op[0]}", f"{op} expected {part!r}, got {a.stdout[pos:pos+70]!r}",
                          answer_witness(history, index, op, obs, prefix, a.stdout[pos:]))
        pos += len(part)
    if a.stdout[pos:] != b"]\n":
        raise Failure("result suffix", repr(a.stdout[pos:pos+70]), a.stdout[pos:])


def compile_probe(source, work, env):
    subprocess.run(["erlc", "+strip_types", "-o", work, source], env=env, cwd=work,
                   stdin=subprocess.DEVNULL, timeout=30, check=True)


def trial(vm, work, env, seed, history):
    ops = complete(history)
    model = oracle(ops, scripted=bool(seed % 2))
    literal = ",".join(f"{{{op},{i},{n}}}" for op, i, n in ops)
    case = work / "timer_prop_case.erl"
    case.write_text("-module(timer_prop_case).\n-export([start/0]).\n"
                    f"start() -> timer_prop:run([{literal}]).\n")
    compile_probe(case, work, env)
    options = dict(env, BLOOM_REPLAY_SEED=str(seed), BLOOM_REPLAY_TRACE="1",
                   BLOOM_REPLAY_EXTERNAL="closed")
    if model.script != "next":
        options["BLOOM_ADVANCE_MS"] = model.script
    cmd = [vm, "-pa", work, "--budget", str(BUDGET), "--schedulers", "1",
           "timer_prop_case", "start"]

    def run():
        return subprocess.run(cmd, env=options, cwd=work, stdin=subprocess.DEVNULL,
                              capture_output=True, timeout=30)

    pair = run(), run()
    try:
        check_pair(*pair, seed, ops, model, history)
    except Failure as problem:
        # For identical inputs even bytes outside the first mismatch must repeat.
        problem.runs = tuple((r.returncode, r.stdout, r.stderr) for r in pair)
        return problem
    return None


def reduce_failure(seed, original, history, failure, check):
    def matches(result):
        return result is not None and result.witness == failure.witness

    def confirm(h, first, reason="reduction unstable"):
        again = check(h)
        if not matches(again) or again.args != first.args or again.runs != first.runs:
            raise SystemExit(f"seed={seed} {reason}, retaining original failure")

    last = failure

    def confirmed(h):
        nonlocal last
        result = check(h)
        if not matches(result):
            return False
        confirm(h, result)
        last = result
        return True

    confirm(history, failure, "did not repeat")
    small = minimize(history, confirmed)
    keep, delays = replay_fields(original, small)
    rebuilt = replay(original, keep, delays)
    if list(rebuilt.items()) != list(small.items()):
        raise SystemExit(f"seed={seed} replay reconstruction failed, retaining original failure")
    confirm(rebuilt, last)
    options = f"--keep {keep}" + (f" --delays {delays}" if delays else "")
    return small, options, last


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("vm", type=Path)
    parser.add_argument("--seed", type=int, default=0)
    parser.add_argument("--count", type=int, default=1)
    parser.add_argument("--keep", help="replay only these original operation numbers, or - for none")
    parser.add_argument("--delays", help="shorten kept delays in ms (operation=ms,...)")
    args = parser.parse_args()
    if args.keep is not None and args.count != 1:
        parser.error("--keep needs one seed")
    if args.count < 1 or not 0 <= args.seed <= MASK - args.count + 1:
        parser.error("expected a nonempty range of unsigned 64-bit seeds")
    vm = args.vm.resolve()
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        env = {k: os.environ[k] for k in ("PATH", "LANG", "LC_ALL", "LD_LIBRARY_PATH") if k in os.environ}
        env.update(HOME=tmp, BLOOM_JIT="off", ERL_CRASH_DUMP=os.devnull, ERL_FLAGS="+S 1")
        for seed in range(args.seed, args.seed + args.count):
            original = generate(seed)
            try:
                history = replay(original, args.keep, args.delays)
            except ValueError as error:
                parser.error(str(error))
            print(f"timer seed={seed} operations={len(history)}", flush=True)
            if seed == args.seed:
                compile_probe(HERE / "timer_prop.erl", work, env)

            def check(h):
                return trial(vm, work, env, seed, h)

            failure = check(history)
            if failure:
                print(f"timer seed={seed} failed: {failure}", file=sys.stderr, flush=True)

                small, options, again = reduce_failure(seed, original, history, failure, check)
                raise SystemExit(f"timer seed={seed} minimized: {again}\n"
                                 f"replay with --seed {seed} {options}\n{small}")
    print(f"passed {args.count} closed timer histories twice")


if __name__ == "__main__":
    main()
