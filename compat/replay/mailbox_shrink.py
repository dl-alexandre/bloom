#!/usr/bin/env python3
"""I6, I7, I13. Shrink a failing mailbox_prop trial and replay its exact diagnostic."""
import argparse
import hashlib
import json
import os
from pathlib import Path
import random
import re
import shlex
import subprocess
import sys
import tempfile

import mailbox_prop as prop


def selective(seed):
    rng = random.Random(seed)
    s, t, u = rng.sample(range(1, 4), 3)
    a, b, c = rng.sample(range(1, 5), 3)
    # Save both a's through a miss and a wake. Only b can win the first
    # either. At the second barrier any of three different senders can win.
    return [["batch", [s, a], [t, a], [s, b]], ["tag", 5], ["miss"], ["wake", u, a],
            ["either", c, b], ["batch", [u, c], [s, b], [t, c]], ["either", c, b],
            ["sender", u], ["tag", a], ["either", b, c], ["any"]]


def fields(op):
    # (domain, value) for every scalar, including nested batch pairs.
    if op[0] == "batch":
        for sender, tag in op[1:]:
            yield "sender", sender
            yield "tag", tag
    elif op[0] == "wake":
        yield "sender", op[1]
        yield "tag", op[2]
    else:
        for value in op[1:]:
            yield ("sender" if op[0] == "sender" else "tag"), value


def rename(op, field, new):
    values = [new if item == field else item[1] for item in fields(op)]
    if op[0] == "batch":
        return ["batch", *(values[i:i+2] for i in range(0, len(values), 2))]
    return [op[0], *values]


def rewrites(plan):
    yield from prop.candidates(plan)
    for i, (left, right) in enumerate(zip(plan, plan[1:])):
        if left[0] == right[0] == "batch" and (len(left) - 1) + (len(right) - 1) <= 32:
            yield plan[:i] + [[*left, *right[1:]]] + plan[i+2:]
    # Lower all uses together. Changing just one end can break the match.
    for field in dict.fromkeys(item for op in plan for item in fields(op)):
        for new in range(1, field[1]):
            yield [rename(op, field, new) for op in plan]
    for i, op in enumerate(plan):
        def replace(other):
            return plan[:i] + [other] + plan[i+1:]

        if op[0] in ("tag", "sender", "either"):
            yield replace(["any"])
        if op[0] == "either":
            for tag in op[1:]:
                yield replace(["tag", tag])
        # Also try lowering a single argument independently.
        for j, (_, value) in enumerate(fields(op)):
            for new in range(1, value):
                other = op.copy()
                if op[0] == "batch":
                    pair = 1 + j // 2
                    other[pair] = op[pair].copy()
                    other[pair][j % 2] = new
                else:
                    other[j+1] = new
                yield replace(other)


def candidates(plan):
    for case, _ in located_candidates(plan, None):
        yield case


def located_candidates(plan, step):
    # Repeated sends and overlapping rewrites often yield identical cases.
    # Bound storage per entry even for the largest accepted literal plans.
    seen = set()
    for case in rewrites(plan):
        index = prop.rewritten_step(plan, case, step)
        if step is not None and index is None:
            continue
        key = index, hashlib.sha256(prop.literal(case).encode()).digest()
        if key not in seen:
            seen.add(key)
            yield case, index


def signature(plan, error):
    """Distinguish missing, spurious, wrong-clause and wrong-identity receives."""
    if not error.kind.startswith("receive-"):
        return error.kind
    # Only read mailbox_prop.check's own receive diagnostic. If its format
    # changes, conservatively require the full diagnostic to stay identical.
    parsed = prop.RECEIVE.fullmatch(str(error))
    if not parsed:
        return error.kind, str(error)
    try:
        op = plan[int(parsed[1]) - 1]
        expected, got = json.loads(parsed[2]), json.loads(parsed[3])
    except (ValueError, IndexError):
        return error.kind, str(error)

    def clause(message):
        tag = message[1]
        if op[0] == "either":
            return op.index(tag) if tag in op else 0
        if op[0] == "tag":
            return tag == op[1]
        if op[0] == "sender":
            return message[0] == op[1]
        return None

    if len(expected) != 1 or len(got) != 1:
        return error.kind, len(expected), len(got)
    a, b = expected[0], got[0]
    return error.kind, clause(a), clause(b), tuple(x == y for x, y in zip(a, b))


def confirm(case, error, test):
    again = test(case)
    if not again or (again.kind, str(again)) != (error.kind, str(error)):
        raise SystemExit("failure did not repeat exactly, retaining original case")


def minimize(plan, error, test):
    confirm(plan, error, test)
    wanted = signature(plan, error)
    # Give repeated occurrences distinct identities even for aliased inputs.
    plan = [op.copy() for op in plan]
    # Every edit decreases (operation count, sum of scalar values).
    # Restart even after a rename since it can unlock earlier deletions.
    while True:
        for case, step in located_candidates(plan, prop.receive_step(plan, error)):
            other = test(case)
            if other and signature(case, other) == wanted and prop.receive_step(case, other) == step:
                confirm(case, other, test)
                plan, error = case, other
                break
        else:
            confirm(plan, error, test)
            return plan, error


def fingerprint(plan, seed, budget, error):
    data = json.dumps([plan, seed, budget, error.kind, str(error)], separators=(",", ":"))
    return hashlib.sha256(data.encode()).hexdigest()


def run(plan, vm, seed, budget, test, expect=None):
    def report(label, case, error=None):
        command = [sys.executable, str(Path(__file__).resolve()), str(vm), "--seed", str(seed),
                   "--budget", str(budget), "--case", json.dumps(case, separators=(",", ":"))]
        if error:
            command.extend(["--expect", fingerprint(case, seed, budget, error)])
        print(f"{label} {error}" if error else label, file=sys.stderr)
        print(shlex.join(command), file=sys.stderr, flush=True)

    def checked(case):
        try:
            return test(case)
        except (SystemExit, subprocess.TimeoutExpired, OSError):
            report("trial interrupted", case)
            raise

    error = checked(plan)
    if expect is not None:
        if not error or fingerprint(plan, seed, budget, error) != expect:
            raise SystemExit(f"recorded failure differs, got {error}")
        confirm(plan, error, checked)
        report("reproduced", plan, error)
        raise SystemExit(1)
    if error:
        report("original", plan, error)
        small, reason = minimize(plan, error, checked)
        report("minimized", small, reason)
        raise SystemExit(1)
    print(f"seed={seed} budget={budget} operations={len(plan)} OTP and replay ok", flush=True)


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("vm", type=lambda p: Path(p).resolve())
    parser.add_argument("--seed", type=int, default=0)
    parser.add_argument("--count", type=int, default=1)
    parser.add_argument("--budget", type=int, default=37)
    source = parser.add_mutually_exclusive_group()
    source.add_argument("--case", type=lambda s: prop.validate(json.loads(s)))
    source.add_argument("--selective", action="store_true", help="use two selective receive barriers")
    parser.add_argument("--expect", help="recheck the literal failure fingerprint without shrinking")
    args = parser.parse_args()
    if not (0 <= args.seed < prop.LIMIT and 1 <= args.count <= prop.LIMIT - args.seed):
        parser.error("expected a nonempty range of unsigned 64-bit seeds")
    if not 1 <= args.budget <= 1_000_000 or (args.case is not None and args.count != 1):
        parser.error("use budget 1..1000000 and a single seed with --case")
    if args.expect is not None and (args.case is None or not re.fullmatch("[a-f0-9]{64}", args.expect)):
        parser.error("--expect requires --case and a SHA-256 hex digest")

    with tempfile.TemporaryDirectory() as directory:
        work = Path(directory)
        env = {k: os.environ[k] for k in ("PATH", "LANG", "LC_ALL", "LD_LIBRARY_PATH") if k in os.environ}
        env.update(HOME=directory, ERL_CRASH_DUMP=os.devnull, BLOOM_JIT="off")
        command = [args.vm, *prop.setup(work, env), "--budget", str(args.budget), "mailbox_prop", "run"]
        generate = selective if args.selective else prop.generate
        for seed in range(args.seed, args.seed + args.count):
            plan = generate(seed) if args.case is None else args.case
            run(plan, args.vm, seed, args.budget,
                lambda case: prop.trial(case, seed, command, work, env), args.expect)


if __name__ == "__main__":
    main()
