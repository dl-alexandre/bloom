#!/usr/bin/env python3
"""I6, I7, I13. Check a generated receive history on OTP and twice in closed replay."""
import argparse
from collections import Counter
from itertools import zip_longest
import json
import os
from pathlib import Path
import random
import re
import shlex
import shutil
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
LIMIT = 2**64
STOCK = ["erl", "+S", "1:1", "-emu_flavor", "emu", "-noshell", "-eval"]


def generate(seed):
    rng = random.Random(seed)
    a, b, c = rng.sample(range(1, 5), 3)
    s, t, u = rng.sample(range(1, 4), 3)
    # The second clause must win on an older message. Retain an earlier
    # nonmatch across a successful receive, a timeout and a blocked receive.
    plan = [["batch", [s, a], [s, b], [s, c], [s, b]],
            ["either", c, b], ["miss"], ["wake", t, a], ["tag", a],
            ["batch", [t, b], [s, b], [u, c], [t, c], [s, a]], ["sender", t], ["any"]]
    for _ in range(rng.randint(3, 7)):
        pairs = [[rng.randint(1, 3), rng.randint(1, 4)] for _ in range(rng.randint(1, 9))]
        plan.append(["batch", *pairs])
        for _ in range(rng.randint(1, 7)):
            sender, tag = rng.choice(pairs)
            plan.append(rng.choice([["tag", tag], ["sender", sender], ["any"], ["miss"],
                                    ["either", *rng.sample(range(1, 5), 2)], ["wake", sender, tag],
                                    ["tag", 5]]))
    return plan


def validate(plan):
    # Only these atoms and bounded positive integers may enter -eval.
    def valid(values, bounds):
        return len(values) == len(bounds) and all(
            type(v) is int and 1 <= v <= n for v, n in zip(values, bounds))

    bounds = {"any": (), "miss": (), "wake": (3, 4), "sender": (3,),
              "tag": (5,), "either": (5, 5)}
    if not isinstance(plan, list) or len(plan) > 128:
        raise ValueError("expected a list of at most 128 operations")
    for op in plan:
        if not isinstance(op, list) or not op or not isinstance(op[0], str):
            raise ValueError("expected an operation")
        name, *args = op
        if name == "batch":
            if 1 <= len(args) <= 32 and all(isinstance(p, list) and valid(p, (3, 4)) for p in args):
                continue
        elif name in bounds and valid(args, bounds[name]):
            continue
        raise ValueError(f"invalid mailbox operation {op!r}")
    return plan


def numbered(plan):
    # Unique identities distinguish even repeated sends of the same tag.
    serial = 0
    for name, *args in validate(plan):
        if name == "batch":
            yield name, [[s, t, serial + i] for i, (s, t) in enumerate(args, 1)]
            serial += len(args)
        elif name == "wake":
            serial += 1
            yield name, [*args, serial]
        else:
            yield name, args


def literal(plan):
    def term(parts):
        return "{" + ",".join(map(str, parts)) + "}"

    ops = []
    for name, args in numbered(plan):
        if name == "batch":
            args = ["[" + ",".join(map(term, args)) + "]"]
        ops.append(term([name, *args]))
    return "[" + ",".join(ops) + "]"


class Failure(Exception):
    def __init__(self, kind, detail):
        self.kind = kind
        super().__init__(f"{kind}: {detail}")


def check(plan, rows):
    """Accept any legal merge at a barrier, then require that exact receive order."""
    if len(rows) != len(plan) + 1:
        raise Failure("row-count", f"expected {len(plan)+1}, got {len(rows)}")
    queue = []
    for i, (name, args) in enumerate(numbered(plan)):
        got = rows[i]
        where = f"step {i+1} {plan[i]}"
        if name == "batch":
            if got[:len(queue)] != queue:
                raise Failure("saved-prefix", f"{where} expected prefix {queue}, got {got}")
            new = got[len(queue):]
            if Counter(map(tuple, new)) != Counter(map(tuple, args)):
                raise Failure("delivery", f"{where} expected a merge of {args}, got {new}")
            for sender in (1, 2, 3):
                if [m for m in new if m[0] == sender] != [m for m in args if m[0] == sender]:
                    raise Failure("sender-order", f"{where} sender {sender}, got {new}")
            queue.extend(new)
            continue
        if name == "wake":
            s, _, serial = args
            queue.append(args)
            expected = [[s, 0, serial]]
        else:
            expected = []
            for j, (sender, tag, _) in enumerate(queue):
                if (name == "any" or (name == "sender" and sender == args[0])
                        or (name in ("tag", "either") and tag in args)):
                    expected = [queue.pop(j)]
                    break
        if got != expected:
            raise Failure("receive-" + name, f"{where} expected {expected}, got {got}")
    if rows[-1] != queue:
        raise Failure("drain", f"expected {queue}, got {rows[-1]}")


def decode(out):
    # Both ~w and vm-cli print a list of rows containing integer triples.
    try:
        triple = rb"\{[0-9]+,[0-9]+,[0-9]+\}"
        row = rb"\[(?:" + triple + rb"(?:," + triple + rb")*)?\]"
        if re.fullmatch(rb"result \[" + row + rb"(?:," + row + rb")*\]\r?\n?", out):
            return json.loads(out[7:].replace(b"{", b"[").replace(b"}", b"]"))
    except (ValueError, RecursionError):
        pass
    raise Failure("protocol", f"bad observation {out[:300]!r}")


def replay(first, second, seed, plan):
    for field in ("returncode", "stdout", "stderr"):
        a, b = getattr(first, field), getattr(second, field)
        if a != b:
            if field == "stderr":
                for i, (left, right) in enumerate(zip_longest(a.splitlines(True), b.splitlines(True)), 1):
                    if left != right:
                        raise Failure("replay-trace", f"line {i}: {left!r} vs {right!r}")
            raise Failure("replay-" + field, f"{str(a)[:300]} vs {str(b)[:300]}")
    if first.returncode:
        outcome = first.stdout.partition(b" ")[0]
        reason = outcome.decode() if outcome in (b"stuck", b"error", b"fault", b"exit") else "exit"
        raise Failure(f"vm-{reason}-{first.returncode}", f"{first.stdout[:300]!r} {first.stderr[-400:]!r}")
    lines = first.stderr.splitlines()
    if (f"replay v1 seed={seed} external=closed advance=next".encode() not in lines
            or not any(line.startswith(b"turn=") for line in lines)
            or not lines[-1].startswith(f"replay seed={seed} turns=".encode())):
        raise Failure("trace", f"missing closed replay evidence for seed {seed}")
    # No overlapping timers. A miss sleeps once. A wake sleeps twice
    # while the parent is waiting, so skipped waits cannot pass silently.
    wanted = sum({"miss": 1, "wake": 2}.get(op[0], 0) for op in plan)
    steps = sum(line.startswith(b"advance=") for line in lines)
    if steps != wanted:
        raise Failure("clock", f"expected {wanted} idle advances, got {steps}")
    if not re.search(rb" steps=" + str(steps).encode() + rb" digest=[0-9]+$", lines[-1]):
        raise Failure("summary", f"incomplete replay summary {lines[-1]!r}")
    return decode(first.stdout)


def setup(work, env):
    about = ('io:format("~s ~s ~s ~s~n",[code:root_dir(),erlang:system_info(otp_release),'
             'erlang:system_info(version),erlang:system_info(emu_flavor)]),halt().')
    info = subprocess.check_output([*STOCK, about], cwd=work, env=env, text=True, timeout=30)
    root, release, version, flavor = info.splitlines()[-1].rsplit(" ", 3)
    otp = Path(root)
    patch = (otp / "releases" / release / "OTP_VERSION").read_text().strip()
    if (release, patch, flavor) != ("29", "29.1.2", "emu"):
        raise SystemExit(f"need OTP 29.1.2 emu, found {patch} {flavor}")
    paths = [item for app in sorted((otp / "lib").iterdir())
             if app.name.split("-")[0] in {"erts", "kernel", "stdlib"}
             for item in ("-pa", app / "ebin")]
    shutil.copyfile(HERE / "mailbox_prop.erl", work / "mailbox_prop.erl")
    return ["-pa", work, *paths, "--otp", release, version, "--schedulers", "1"]


def trial(plan, seed, command, work, env):
    def run(cmd, **extra):
        return subprocess.run(cmd, cwd=work, env={**env, **extra}, stdin=subprocess.DEVNULL,
                              capture_output=True, timeout=30)

    # Compile with stock and run in a fresh process with an empty inbox.
    program = ('{ok,mailbox_prop}=compile:file("mailbox_prop.erl",'
               "[strip_types,report,{d,'PLAN'," + literal(plan) + "}]),"
               '{module,mailbox_prop}=code:load_abs(filename:absname("mailbox_prop")),'
               'Parent=self(), spawn_link(fun()->Parent!{rows,mailbox_prop:run()} end),'
               'receive {rows,Rows}->io:format("result ~w~n",[Rows]) end, halt().')
    stock = run([*STOCK, program])
    if stock.returncode:
        raise SystemExit(f"stock/compile failed: {stock.stdout[:400]!r} {stock.stderr[-400:]!r}")
    try:
        check(plan, decode(stock.stdout.splitlines()[-1] if stock.stdout else b""))
    except Failure as error:
        raise SystemExit(f"stock: {error}") from error
    options = dict(BLOOM_REPLAY_SEED=str(seed), BLOOM_REPLAY_TRACE="1", BLOOM_REPLAY_EXTERNAL="closed")
    try:
        rows = replay(run(command, **options), run(command, **options), seed, plan)
        check(plan, rows)
    except Failure as error:
        return error
    return None


def deletions(items):
    size = len(items)
    while size:
        for start in range(0, len(items) - size + 1, size):
            yield items[:start] + items[start + size:]
        size //= 2


def candidates(plan):
    yield from deletions(plan)
    for i, op in enumerate(plan):
        if op[0] == "batch":
            for pairs in deletions(op[1:]):
                if pairs:
                    yield plan[:i] + [["batch", *pairs]] + plan[i+1:]


RECEIVE = re.compile(r"receive-\w+: step (\d+) \[.*?\] expected (.*), got (.*)")


def receive_step(plan, error):
    parsed = RECEIVE.fullmatch(str(error))
    if parsed and 1 <= int(parsed[1]) <= len(plan):
        return int(parsed[1]) - 1


def rewritten_step(plan, case, step):
    # Renames and single-operation edits preserve positions. Deletions and
    # batch merges retain the original receive objects even for equal queries.
    if step is None or len(case) == len(plan):
        return step
    return next((i for i, op in enumerate(case) if op is plan[step]), None)


def minimize(plan, failure, test):
    # Give every receive its own identity even for aliased inputs.
    plan = [op.copy() for op in plan]
    # Restart after every accepted cut. Recompile and re-run both engines
    # because deleting even one send can change the schedule and the merge.
    while True:
        step = receive_step(plan, failure)
        for candidate in candidates(plan):
            index = rewritten_step(plan, candidate, step)
            if step is not None and index is None:
                continue
            other = test(candidate)
            if other and other.kind == failure.kind and receive_step(candidate, other) == index:
                plan, failure = candidate, other
                break
        else:
            return plan, failure


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("vm", type=lambda p: Path(p).resolve())
    parser.add_argument("--seed", type=int, default=0)
    parser.add_argument("--count", type=int, default=1, help="consecutive seeds")
    parser.add_argument("--budget", type=int, default=37)
    parser.add_argument("--case", type=lambda s: validate(json.loads(s)), help="literal JSON plan")
    args = parser.parse_args()
    if not (0 <= args.seed < LIMIT and 1 <= args.count <= LIMIT - args.seed):
        parser.error("expected a nonempty range of unsigned 64-bit seeds")
    if not 1 <= args.budget <= 1_000_000 or (args.case is not None and args.count != 1):
        parser.error("use budget 1..1000000 and a single seed with --case")

    with tempfile.TemporaryDirectory() as directory:
        work = Path(directory)
        env = {k: os.environ[k] for k in ("PATH", "LANG", "LC_ALL", "LD_LIBRARY_PATH") if k in os.environ}
        env.update(HOME=directory, ERL_CRASH_DUMP=os.devnull, BLOOM_JIT="off")
        command = [args.vm, *setup(work, env), "--budget", str(args.budget), "mailbox_prop", "run"]
        for seed in range(args.seed, args.seed + args.count):
            plan = generate(seed) if args.case is None else args.case

            def test(case):
                return trial(case, seed, command, work, env)

            def reproduce(case):
                print(shlex.join(["python3", str(Path(__file__).resolve()), str(args.vm),
                                  "--seed", str(seed), "--budget", str(args.budget),
                                  "--case", json.dumps(case, separators=(",", ":"))]), file=sys.stderr)

            try:
                error = test(plan)
            except (SystemExit, subprocess.TimeoutExpired, OSError):
                reproduce(plan)
                raise
            if error:
                print(f"original {error}", file=sys.stderr)
                reproduce(plan)
                again = test(plan)
                if not again or (again.kind, str(again)) != (error.kind, str(error)):
                    raise SystemExit("failure did not repeat, retaining original case")
                small, reason = minimize(plan, error, test)
                confirmed = test(small)
                if not confirmed or (confirmed.kind, str(confirmed)) != (reason.kind, str(reason)):
                    raise SystemExit("reduced case did not repeat, retaining original case")
                print(f"minimized {confirmed}", file=sys.stderr)
                reproduce(small)
                raise SystemExit(1)
            print(f"seed={seed} budget={args.budget} operations={len(plan)} OTP and replay ok", flush=True)


if __name__ == "__main__":
    main()
