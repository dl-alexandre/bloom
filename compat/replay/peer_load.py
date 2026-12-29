#!/usr/bin/env python3
"""I6 I7 I9 I11 I13. Matched closed handovers with a waiting or busy peer."""
import argparse
from hashlib import sha256
from itertools import zip_longest
import json
from pathlib import Path
import re
import subprocess
import sys
import tempfile

from run import HERE, call

CASES = {
    "direct": ("direct", "1,1", "{ok,data,closed}"),
    "poll": ("poll", "1,1", "{ok,data,closed}"),
    "late_direct": ("direct", "2", "{failed,data,closed}"),
    "late_poll": ("poll", "2", "{failed,data,closed}"),
    "strict": ("strict", "2", "peer_already_closed"),
}
ARMS = ("idle", "busy")
SEEDS = (0, 42)
BUDGET = 37
TURN = re.compile(r"turn=(\d+) pid=(\d+) budget=(\d+) ns=(\d+) reductions=(\d+) runnable=\d+ digest=(\d+)")
ALARM = re.compile(r"expire=message pid=(\d+) ns=(\d+)")


def installation(work):
    about = ('io:format("~s ~s ~s ~p",[code:root_dir(),erlang:system_info(otp_release),'
             'erlang:system_info(version),erlang:system_info(emu_flavor)]),halt().')
    p = call(["erl", "+S", "1", "-noshell", "-eval", about], work, {"HOME": str(work)}, timeout=30)
    p.check_returncode()
    root, release, version, flavor = p.stdout.decode().splitlines()[-1].rsplit(" ", 3)
    root = Path(root)
    if (release, flavor) != ("29", "emu"):
        raise ValueError("use the OTP 29.1.2 emu installation")
    stamp = root / "releases" / release / "OTP_VERSION"
    if not stamp.exists():
        stamp = root / "OTP_VERSION"
    if stamp.read_text().strip() != "29.1.2":
        raise ValueError("wrong OTP patch release")
    return root, release, version


def inputs(case, arm, seed):
    if case not in CASES or arm not in ARMS or type(seed) is not int or seed not in SEEDS:
        raise ValueError("unknown closed case, arm or seed")
    name, steps, _ = CASES[case]
    return dict(case=case, arm=arm, function=f"{name}_{arm}", seed=seed, steps=steps,
                budget=BUDGET, schedulers=1, external="closed")


def observe(vm, work, otp, case, arm, seed):
    record = inputs(case, arm, seed)
    env = dict(HOME=str(work), BLOOM_REPLAY_SEED=str(seed), BLOOM_REPLAY_TRACE="1",
               BLOOM_REPLAY_EXTERNAL="closed", BLOOM_ADVANCE_MS=record["steps"])
    cmd = [vm, "-pa", work, *otp, "--budget", str(BUDGET), "--schedulers", "1",
           "peer_load", record["function"]]
    p = call(cmd, work, env, timeout=30)
    return dict(record, status=p.returncode, output=p.stdout.decode(), trace=p.stderr.decode().splitlines())


def selection(path):
    def unique(pairs):
        obj = dict(pairs)
        if len(obj) != len(pairs):
            raise ValueError("duplicate JSON field")
        return obj

    record = json.loads(path.read_text(), object_pairs_hook=unique)
    case, arm, seed = record["case"], record["arm"], record["seed"]
    if path.name != f"{case}-{arm}-{seed}.json" or path.with_suffix(".again.json").exists():
        raise ValueError("wrong load filename or campaign divergence")
    return record


def check(record, case, arm, seed):
    fields = inputs(case, arm, seed)
    if set(record) != fields.keys() | {"trace", "output", "status"}:
        raise ValueError("wrong recording fields")
    if type(record["status"]) is not int or not isinstance(record["output"], str):
        raise ValueError("invalid status or output")
    for key, value in fields.items():
        if type(record[key]) is not type(value) or record[key] != value:
            raise ValueError(f"wrong {key}")
    _, steps, expected = CASES[case]
    trace = record["trace"]
    if not isinstance(trace, list) or not trace or trace[0] != f"replay v1 seed={seed} external=closed advance={steps}":
        raise ValueError("wrong replay header")
    # No turn may intervene between the two expiries on a single step.
    events = (["advance=1 ns=3000000 next=2000000", 3000000, 3000000] if steps == "2" else
              ["advance=1 ns=2000000 next=2000000", 2000000,
               "advance=2 ns=3000000 next=3000000", 3000000])
    now, turns, reductions = 1000000, 0, 0
    targets, window = [], []
    for line in trace[1:-1]:
        if match := TURN.fullmatch(line):
            n, pid, budget, ns, total, digest = map(int, match.groups())
            turns += 1
            if n != turns or not 1 <= budget <= BUDGET or ns != now or total < reductions:
                raise ValueError(f"bad turn {turns}")
            reductions = total
            if events and isinstance(events[0], int):
                raise ValueError("turn before delivery")
            if now == (3000000 if steps == "2" else 2000000):
                window.append(pid)
        elif events and line == events[0]:
            events.pop(0)
            now = events[0]
        elif (alarm := ALARM.fullmatch(line)) and events and int(alarm[2]) == events[0]:
            targets.append(int(alarm[1]))
            events.pop(0)
        else:
            raise ValueError("unexpected replay event")
    if events or len(set(targets)) != 2 or not turns:
        raise ValueError("missing or misdirected delivery")
    summary = (f"replay seed={seed} turns={turns} pid={pid} budget={budget} ns=3000000 "
               f"steps={len(steps.split(','))} digest={digest}")
    if ns != 3000000 or trace[-1] != summary:
        raise ValueError("inconsistent replay summary")
    old, parent = targets
    workers = set(window) - {old, parent}
    if len(workers) != 1 or old not in window or parent not in window:
        raise ValueError("missing handover participant")
    worker = workers.pop()
    visits = [i for i, pid in enumerate(window) if pid == worker]
    if old not in window[visits[0]+1:visits[-1]]:
        raise ValueError("no old-owner turn between worker turns")
    status, output = record["status"], record["output"].strip()
    if case == "strict":
        match = re.fullmatch(r"error +\{ *peer_already_closed, *(\[.*\]) *\}", output)
        if status != 1 or not match:
            raise ValueError("wrong negative control")
        # Require one complete stack list. Frame contents depend on the build.
        depth = 0
        for char in match[1][:-1]:
            depth += (char == "[") - (char == "]")
            if depth <= 0:
                raise ValueError("trailing strict output")
        if depth != 1:
            raise ValueError("incomplete stack")
    elif status != 0 or not re.fullmatch("result +" + re.escape(expected).replace(",", ", *"), output):
        raise ValueError(f"expected {expected}, status {status}")
    return len(visits)


def compare(a, b):
    for n, (left, right) in enumerate(zip_longest(a["trace"], b["trace"]), 1):
        if left != right:
            raise ValueError(f"trace line {n} differs")
    if a != b:
        raise ValueError("result or inputs changed")


def save(path, record):
    with path.open("x") as f:
        json.dump(record, f, indent=2)


RECEIPT = "peer-load.sha256"


def include(digest, record):
    digest.update((json.dumps(record, sort_keys=True) + "\n").encode())


def fresh(records):
    records.mkdir(parents=True, exist_ok=True)
    if any(records.iterdir()):
        raise FileExistsError(f"expected empty records directory: {records}")


def campaign(run, records):
    fresh(records)
    # Reserve exclusively. Leave an empty receipt on interruption or failure.
    with (records / RECEIPT).open("x") as receipt:
        digest = sha256()
        collect(run, records, digest)
        receipt.write(digest.hexdigest() + "\n")


def collect(run, records, digest):
    for case in CASES:
        for seed in SEEDS:
            counts = {}
            for arm in ARMS:
                path = records / f"{case}-{arm}-{seed}.json"
                if path.exists():
                    raise FileExistsError(path)
                first = run(case, arm, seed)
                save(path, first)
                again = run(case, arm, seed)
                try:
                    compare(first, again)
                    counts[arm] = check(first, case, arm, seed)
                except ValueError as exc:
                    save(path.with_suffix(".again.json"), again)
                    raise ValueError(f"{path} {exc}") from exc
                include(digest, first)
                print(f"{path} status={first['status']} worker_turns={counts[arm]}")
            if counts["busy"] <= counts["idle"]:
                raise ValueError(f"{case} seed={seed} no added worker turns")


def main():
    parser = argparse.ArgumentParser(description=__doc__, allow_abbrev=False)
    parser.add_argument("vm", type=Path)
    action = parser.add_mutually_exclusive_group(required=True)
    action.add_argument("--records", type=Path, action="append")
    action.add_argument("--reproduce", type=Path, action="append")
    args = parser.parse_args()
    choices = args.records or args.reproduce
    if len(choices) != 1:
        parser.error("select exactly one path")
    path, = choices
    if args.records:
        fresh(path)
    else:
        saved = selection(path)
        check(saved, saved["case"], saved["arm"], saved["seed"])
    vm = args.vm.resolve()
    with tempfile.TemporaryDirectory() as directory:
        work = Path(directory)
        root, release, version = installation(work)
        paths = [x for app in sorted((root / "lib").iterdir())
                 if app.name.split("-")[0] in {"erts", "kernel", "stdlib"}
                 for x in ("-pa", app / "ebin")]
        otp = [*paths, "--otp", release, version]
        call([root / "bin/erlc", "+strip_types", "-o", work, HERE / "peer_load.erl"],
             work, {"HOME": directory}, timeout=30).check_returncode()

        def run(case, arm, seed):
            return observe(vm, work, otp, case, arm, seed)

        if args.records:
            campaign(run, path)
        else:
            current = run(saved["case"], saved["arm"], saved["seed"])
            compare(saved, current)
            check(current, saved["case"], saved["arm"], saved["seed"])
            print(f"matched {path} status={current['status']}")
            return current["status"]


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (ValueError, KeyError, IndexError, TypeError, OSError, subprocess.SubprocessError) as exc:
        print(f"closed peer load check failed: {exc}", file=sys.stderr)
        raise SystemExit(2) from exc
