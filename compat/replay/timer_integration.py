#!/usr/bin/env python3
"""I6 I7 I13. Opt-in end-to-end check of closed timer reduction and CLI replay."""
import argparse
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent
FULL = ["--seed", "1"]
SMALL = [*FULL, "--keep", "3,6,8", "--delays", "3=1"]
# Only operation 8 cancels reference 3 synchronously in this seed. The
# following observations differ after reduction, so stop at the delimiter.
SIGNATURE = "answer cancel: ('cancel', 3, 0) expected b',{1,false}', got b',{1,0},"
HISTORY = "{3: ('abs_start', 3, 1), 6: ('acancel', 3, 0), 8: ('cancel', 3, 0)}"


def make_mutant(work):
    # Preserve the real cancellation, including all its side effects. Only
    # the guest's report of an already absent timer changes.
    source = (HERE / "timer_prop.erl").read_text()
    old = "step(cancel, I, _, R) -> {erlang:cancel_timer(map_get(I,R)), R};"
    new = """step(cancel, I, _, R) ->
    case erlang:cancel_timer(map_get(I,R)) of
        false -> {0,R};
        Left -> {Left,R}
    end;"""
    if source.count(old) != 1:
        raise SystemExit("expected one synchronous cancellation in timer_prop.erl")
    (work / "timer_prop.erl").write_text(source.replace(old, new))
    for name in ("timer_prop.py", "timer_shrink.py"):
        shutil.copyfile(HERE / name, work / name)


def run(directory, vm, args, count, *, mutant=False):
    cmd = [sys.executable, "-B", directory / "timer_prop.py", vm, *args]
    result = subprocess.run(cmd, stdin=subprocess.DEVNULL, capture_output=True, text=True)
    progress = f"timer seed=1 operations={count}\n"

    def reject():
        raise SystemExit(f"{'mutant' if mutant else 'control'} {args} exited {result.returncode}\n"
                         f"{result.stdout}{result.stderr}")

    if not mutant:
        if result.returncode or result.stdout != progress + "passed 1 closed timer histories twice\n":
            reject()
        return

    lines = result.stderr.splitlines()
    if result.returncode != 1 or result.stdout != progress or len(lines) != 4:
        reject()
    failed, minimized, replay, history = lines
    if (not failed.startswith("timer seed=1 failed: " + SIGNATURE)
            or not minimized.startswith("timer seed=1 minimized: " + SIGNATURE)
            or not replay.startswith("replay with ") or history != HISTORY):
        reject()
    options = replay.removeprefix("replay with ").split()
    if options != SMALL:
        reject()
    return options, failed, minimized


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("vm", type=Path)
    vm = parser.parse_args().vm.resolve()
    run(HERE, vm, FULL, 54)
    with tempfile.TemporaryDirectory() as tmp:
        work = Path(tmp)
        make_mutant(work)
        options, _, minimized = run(work, vm, FULL, 54, mutant=True)
        run(HERE, vm, options, 3)
        _, failed, repeated = run(work, vm, options, 3, mutant=True)
        if failed.replace(" failed: ", " minimized: ", 1) != minimized or repeated != minimized:
            raise SystemExit("replayed diagnostic differs from the reduced failure")
    print("timer seed=1 reproduced the wrong cancellation at operation 8 with", *options)


if __name__ == "__main__":
    main()
