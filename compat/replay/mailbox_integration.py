#!/usr/bin/env python3
"""I6, I7, I13. Exercise the mailbox reducer and its emitted command with a faulty guest.

Run python3 -B compat/replay/mailbox_integration.py ./vm-cli with OTP 29.1.2
emu on PATH and an executable temporary directory. Only the private faulty/0
entry point searches by clause before message age. One sender fixes FIFO order.
The test exits zero only after checking the failure reports and clean controls.
"""
import argparse
import json
import os
from pathlib import Path
import shlex
import shutil
import subprocess
import sys
import tempfile

import mailbox_prop as prop
import mailbox_shrink as shrink


HERE = Path(__file__).resolve().parent
SEED, BUDGET = 42, 37
ORIGINAL = [["miss"], ["batch", [1, 3], [1, 1], [1, 2]], ["either", 2, 1], ["any"]]
REDUCED = [["batch", [1, 1], [1, 2]], ["either", 2, 1]]


def fixture(work, vm):
    # The CLI resolves the probe next to itself. Keep both Python files
    # byte-identical and add a second entry point to a private guest only.
    for name in ("mailbox_prop.py", "mailbox_shrink.py"):
        shutil.copyfile(HERE / name, work / name)
    source = (HERE / "mailbox_prop.erl").read_text()
    for anchor, replacement in (
        ("-export([run/0]).", "-export([run/0, faulty/0])."),
        ("?PLAN", "Plan"),
        ("run() ->", """run() -> execute(?PLAN).
faulty() -> execute([priority(Op) || Op <- ?PLAN]).

priority({either,A,B}) -> {first,A,B};
priority(Op) -> Op.

execute(Plan) ->"""),
        ("observe({either,A,B}, _) ->", """observe({first,A,B}, Workers) ->
    case observe({tag,A}, Workers) of
        [] -> observe({tag,B}, Workers);
        Hit -> Hit
    end;
observe({either,A,B}, _) ->"""),
    ):
        if source.count(anchor) != 1:
            raise SystemExit(f"unexpected mailbox guest near {anchor!r}")
        source = source.replace(anchor, replacement)
    (work / "mailbox_prop.erl").write_text(source)

    # Stock always calls run/0. Route only the two closed executions to
    # faulty/0, leaving their seed, trace, scheduler and budget untouched.
    shim = work / "faulty-vm"
    shim.write_text(f"""#!/usr/bin/env bash
set -eu
[[ ${{*: -2}} == 'mailbox_prop run' ]] || exit 64
exec {shlex.quote(str(vm))} "${{@:1:$#-1}}" faulty
""")
    shim.chmod(0o700)
    return shim


def command(work, vm, plan):
    return [sys.executable, str(work / "mailbox_shrink.py"), str(vm),
            "--seed", str(SEED), "--budget", str(BUDGET),
            "--case", json.dumps(plan, separators=(",", ":"))]


def invoke(argv, status):
    result = subprocess.run(argv, capture_output=True, text=True,
                            env={**os.environ, "PYTHONDONTWRITEBYTECODE": "1"})
    if result.returncode != status:
        raise SystemExit(f"unexpected exit {result.returncode}\n{result.stdout}{result.stderr}")
    return result.stderr.splitlines()


def report(lines, label, work, shim, plan, step, serial):
    error = prop.Failure("receive-either", f"step {step} ['either', 2, 1] "
                         f"expected [[1, 1, {serial}]], got [[1, 2, {serial+1}]]")
    expected = command(work, shim, plan) + ["--expect", shrink.fingerprint(plan, SEED, BUDGET, error)]
    if len(lines) != 2 or lines[0] != f"{label} {error}" or shlex.split(lines[1]) != expected:
        raise SystemExit(f"unexpected {label} report {lines!r}")
    if shrink.signature(plan, error) != ("receive-either", 2, 1, (True, False, False)):
        raise SystemExit(f"changed wrong-clause signature for {plan!r}")
    return shlex.split(lines[1])


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("vm", type=Path)
    vm = parser.parse_args().vm.resolve(strict=True)
    with tempfile.TemporaryDirectory() as directory:
        work = Path(directory).resolve()
        shim = fixture(work, vm)
        invoke(command(work, vm, ORIGINAL), 0)
        log = invoke(command(work, shim, ORIGINAL), 1)
        report(log[:2], "original", work, shim, ORIGINAL, 3, 2)
        replay = report(log[2:], "minimized", work, shim, REDUCED, 2, 1)
        # Execute the actual emitted argv in a fresh interpreter, without a shell.
        report(invoke(replay, 1), "reproduced", work, shim, REDUCED, 2, 1)
        clean = command(work, vm, REDUCED)
        invoke(clean, 0)
        if invoke(clean + replay[-2:], 1) != ["recorded failure differs, got None"]:
            raise SystemExit("clean guest did not reject the recorded fault")
    print("mailbox integration ok, reproduced receive-either clause 2 -> 1", json.dumps(REDUCED))


if __name__ == "__main__":
    main()
