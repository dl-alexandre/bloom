#!/usr/bin/env python3
"""I6 I7 I11 I13. Closed, modeled handovers and close notifications."""
import argparse
from itertools import zip_longest
import json
import os
from pathlib import Path
import re
import subprocess
import sys
import tempfile


HERE = Path(__file__).resolve().parent
# Each entry explicitly supplies every clock step. The callback race never
# goes idle until both deliveries, and needs no clock script.
CASES = {
    "direct": ("direct", "1,1", "{ok,data,closed}"),
    "poll": ("poll", "1,1", "{ok,data,closed}"),
    "late_direct": ("direct", "2", "{failed,data,closed}"),
    "late_poll": ("poll", "2", "{failed,data,closed}"),
    "strict": ("strict", "2", "peer_already_closed"),
    "callbacks": ("callbacks", None, "ok"),
    "unfiltered": ("unfiltered", None, "stale_close"),
}
BUDGET = 37
SEEDS = range(16)


def check(record):
    case, seed = record["case"], record["seed"]
    function, steps, expected = CASES[case]
    if (record["function"], record["steps"], record["budget"]) != (function, steps, BUDGET):
        raise ValueError("wrong scenario inputs")
    trace = record["trace"]
    prefix = f"replay v1 seed={seed} external=closed advance={steps or 'next'}"
    if not trace or trace[0] != prefix:
        raise ValueError("wrong replay inputs")
    turns = [line for line in trace if line.startswith("turn=")]
    if not turns or not trace[-1].startswith(f"replay seed={seed} turns={len(turns)} "):
        raise ValueError("missing turns or replay summary")
    for i, turn in enumerate(turns, 1):
        if not turn.startswith(f"turn={i} "):
            raise ValueError(f"missing or repeated turn {i}")
    advances = [line for line in trace if line.startswith("advance=")]
    alarms = [re.sub(r"pid=\d+ ", "", line) for line in trace if line.startswith("expire=")]
    wanted = []
    if steps:
        wanted = ["advance=1 ns=3000000 next=2000000"] if steps == "2" else [
            "advance=1 ns=2000000 next=2000000", "advance=2 ns=3000000 next=3000000"]
    if advances != wanted:
        raise ValueError(f"unexpected manual clock advances {advances}")
    if f" steps={len(wanted)} " not in trace[-1]:
        raise ValueError("inconsistent replay step count")
    times = {"1,1": [2, 3], "2": [3, 3], None: []}[steps]
    if alarms != [f"expire=message ns={ms * 1000000}" for ms in times]:
        raise ValueError(f"unexpected alarm delivery {alarms}")
    status, output = record["status"], record["output"].strip()
    if case in ("strict", "unfiltered"):
        if case == "unfiltered" and (status, output) == (0, "result ok"):
            return "current"
        if status == 1 and re.match(r"error\s+\{?\s*" + expected + r"(?=[,}\s]|$)", output):
            return expected
    elif status == 0 and output.replace(" ", "") == "result" + expected:
        return expected
    raise ValueError(f"{case} seed={seed} unexpected result, status {status}, expected {expected}")


def compare(a, b):
    for n, (left, right) in enumerate(zip_longest(a["trace"], b["trace"]), 1):
        if left != right:
            raise ValueError(f"{a['case']} seed={a['seed']} trace line {n}: {left!r} vs {right!r}")
    if a != b:
        raise ValueError(f"{a['case']} seed={a['seed']} result or inputs changed")


def observe(vm, work, env, otp, case, seed):
    function, steps, _ = CASES[case]
    options = dict(env, BLEAM_REPLAY_SEED=str(seed), BLEAM_REPLAY_TRACE="1",
                   BLEAM_REPLAY_EXTERNAL="closed")
    if steps:
        options["BLEAM_ADVANCE_MS"] = steps
    args = [vm, "-pa", work, *otp, "--budget", str(BUDGET), "--schedulers", "1",
            "peer_schedule", function]
    p = subprocess.run(args, cwd=work, env=options, stdin=subprocess.DEVNULL,
                       capture_output=True, text=True, timeout=30)
    return dict(case=case, seed=seed, steps=steps, budget=BUDGET, function=function,
                status=p.returncode, output=p.stdout, trace=p.stderr.splitlines())


def campaign(run, records):
    records.mkdir(parents=True, exist_ok=True)
    outcomes = set()
    for case in CASES:
        for seed in SEEDS if case in ("callbacks", "unfiltered") else (0, 42):
            first = run(case, seed)
            path = records / f"{case}-{seed}.json"
            with path.open("x") as f:
                json.dump(first, f, indent=2)
            again = run(case, seed)
            try:
                compare(first, again)
                outcome = check(first)
            except ValueError:
                with path.with_suffix(".again.json").open("x") as f:
                    json.dump(again, f, indent=2)
                raise
            if case == "unfiltered":
                outcomes.add(outcome)
            print(f"modeled {case} seed={seed} status={first['status']} {outcome} {path}")
    if outcomes != {"current", "stale_close"}:
        raise ValueError(f"did not explore both callback orders: {outcomes}")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("vm", type=Path)
    action = parser.add_mutually_exclusive_group(required=True)
    action.add_argument("--records", type=Path)
    action.add_argument("--reproduce", type=Path)
    args = parser.parse_args()
    vm = args.vm.resolve()
    env = {k: os.environ[k] for k in ("PATH", "LANG", "LC_ALL", "LD_LIBRARY_PATH") if k in os.environ}
    env.update(BLEAM_JIT="off", ERL_CRASH_DUMP=os.devnull)
    with tempfile.TemporaryDirectory() as directory:
        work = Path(directory)
        env["HOME"] = directory
        about = 'io:format("~s ~s ~s",[code:root_dir(),erlang:system_info(otp_release),erlang:system_info(version)]),halt().'
        root, release, version = subprocess.check_output(
            ["erl", "+S", "1", "-noshell", "-eval", about], env=env, cwd=work,
            text=True, timeout=30).splitlines()[-1].rsplit(" ", 2)
        if release != "29":
            raise ValueError("use OTP 29 to compile the probe")
        paths = [x for app in sorted((Path(root) / "lib").iterdir())
                 if app.name.split("-")[0] in {"erts", "kernel", "stdlib"}
                 for x in ("-pa", app / "ebin")]
        otp = [*paths, "--otp", release, version]
        subprocess.run(["erlc", "+strip_types", "-o", work, HERE / "peer_schedule.erl"],
                       cwd=work, env=env, timeout=30, check=True)

        def run(case, seed):
            return observe(vm, work, env, otp, case, seed)

        if args.records:
            campaign(run, args.records)
        else:
            saved = json.loads(args.reproduce.read_text())
            case, seed = saved["case"], saved["seed"]
            if case not in CASES or type(seed) is not int or not 0 <= seed < 2**64:
                raise ValueError("invalid scenario or seed")
            current = run(case, seed)
            compare(saved, current)
            print(f"matched modeled {case} seed={seed} status={current['status']} {check(current)}")
            return current["status"]


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (ValueError, KeyError, TypeError, OSError, subprocess.SubprocessError) as exc:
        print(f"peer schedule check failed: {exc}", file=sys.stderr)
        raise SystemExit(2) from exc
