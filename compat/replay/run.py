#!/usr/bin/env python3
"""I6 I7 I8 I9 I13. Live observations first, then closed, repeatable runs."""
import argparse
from collections import Counter
from itertools import zip_longest
from pathlib import Path
import os
import re
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
ROOT = HERE.parents[1]
ENV = {k: os.environ[k] for k in ("PATH", "LANG", "LC_ALL", "LD_LIBRARY_PATH") if k in os.environ}
ENV.update(BLOOM_JIT="off", ERL_CRASH_DUMP=os.devnull)
ROW = re.compile(rb"^\{peer,(\d+),(direct|poll),(\d+),(ok|failed),(\w+),(\w+)\}$", re.M)


def call(args, cwd, additions=None, timeout=60):
    return subprocess.run(args, cwd=cwd, env={**ENV, **(additions or {})},
                          stdin=subprocess.DEVNULL, capture_output=True, timeout=timeout)


def live(args, work, otp):
    own = work / "bloom"
    subprocess.run([ROOT / "scripts/otp.sh", otp, args.vm, own], check=True, env=ENV)
    args.records.mkdir(parents=True, exist_ok=True)
    problems = []
    for n in (1, 2, 8):
        for side, installation in (("bloom", own), ("stock", otp)):
            cmd = [installation / "bin/erl", "+S", f"{n}:{n}", "-noshell", "-pa", work,
                   "-s", "closed_peer", "run"]
            p = call(cmd, work, timeout=180)
            rows = ROW.findall(p.stdout.replace(b"\r", b""))
            if p.returncode or len(rows) != 600:
                raise SystemExit(f"{side} +S {n}: status {p.returncode}, saw {len(rows)}/600 attempts")
            # Persist only the public fixture fields. No arbitrary process output.
            with (args.records / f"{side}-{n}.tsv").open("w") as f:
                print("online\tmode\tattempt\ttransfer\tfirst\tsecond", file=f)
                for row in rows:
                    print(b"\t".join(row).decode(), file=f)
            for mode in (b"direct", b"poll"):
                observations = [(int(i), state, a, b) for online, m, i, state, a, b in rows
                                if int(online) == n and m == mode]
                if [row[0] for row in observations] != list(range(1, 301)):
                    raise SystemExit(f"{side} +S {n} {mode.decode()}: missing or repeated attempt")
                counts = Counter(row[1:] for row in observations)
                wins = counts.pop((b"ok", b"data", b"closed"), 0)
                label = f"{side} +S {n} {mode.decode()}"
                print(f"{label}: {wins}/300 ordered, other outcomes {dict(counts)}", flush=True)
                if wins < 225 or any(state == b"ok" for state, _, _ in counts):
                    problems.append(label)
    if problems:
        raise SystemExit("live transfer failure: " + ", ".join(problems))


def closed(args, work, otp, release, version):
    paths = [item for app in sorted((otp / "lib").iterdir())
             if app.name.split("-")[0] in {"erts", "kernel", "stdlib"}
             for item in ("-pa", app / "ebin")]

    def probe(name, seed=42, steps=None, status=0, schedulers=1, live_inputs=False):
        options = dict(BLOOM_REPLAY_SEED=str(seed), BLOOM_REPLAY_TRACE="1")
        if steps is not None:
            options["BLOOM_ADVANCE_MS"] = steps
        if live_inputs:
            options["BLOOM_REPLAY_EXTERNAL"] = "live"
        p = call([args.vm, "-pa", work, *paths, "--otp", release, version, "--budget", "37",
                  "--schedulers", str(schedulers), "clock_probe", name], work, options)
        if p.returncode != status:
            lines = [line for line in p.stderr.splitlines()
                     if line.startswith((b"turn=", b"advance=", b"replay"))]
            raise SystemExit(f"{name} seed={seed}: status {p.returncode}, expected {status}, "
                             f"result {p.stdout[:300]!r}, trace tail {lines[-5:]!r}")
        return p.stdout.strip(), p.stderr.splitlines()

    def twice(name, **kw):
        out, trace = probe(name, **kw)
        again, more = probe(name, **kw)
        for i, (a, b) in enumerate(zip_longest(trace, more)):
            if a != b:
                raise SystemExit(f"{name} {kw} first difference on trace line {i+1}: {a!r} vs {b!r}")
        if out != again or not trace or not trace[-1].startswith(b"replay seed="):
            raise SystemExit(f"{name} {kw} inconsistent result or missing replay summary")
        return out, trace

    for name in ("clocks", "timers", "timer_floor", "selective", "suspended", "names", "large", "script"):
        out, trace = twice(name, steps="0,2,5" if name == "script" else None)
        if out != b"result ok":
            raise SystemExit(f"{name} returned {out!r}")
        if name == "names" and sum(t.startswith(b"advance=") for t in trace) != 1:
            raise SystemExit("a cancelled deadline advanced time")
        print(name, trace[-1].decode())
    # Exercise the real library boundary too, without any external event.
    if probe("timers", live_inputs=True)[0] != b"result ok":
        raise SystemExit("library-mode timer failure")
    schedules = set()
    winners = set()
    for seed in range(16):
        out, trace = twice("contenders", seed=seed)
        if out.replace(b" ", b"") not in (b"result{left,right}", b"result{right,left}"):
            raise SystemExit(f"unexpected contenders result {out!r}")
        schedules.add(tuple(t for t in trace if t.startswith(b"turn=")))
        winners.add(out)
    if len(schedules) < 2 or len(winners) < 2:
        raise SystemExit("seeds failed to explore both winners")
    for name, status, reason in (("stuck", 1, b"stuck"), ("failure", 1, b"replay_probe")):
        out, trace = twice(name, status=status)
        if reason not in out or not any(t.startswith(b"turn=") for t in trace):
            raise SystemExit(f"{name}: missing failure evidence")
    for kw, reason in ((dict(steps="2"), b"exhausted"), (dict(steps="-1"), b"expected"),
                       (dict(schedulers=2), b"one scheduler"), (dict(seed="bad"), b"expected")):
        _, trace = probe("script", status=2, **kw)
        if not any(reason in line for line in trace):
            raise SystemExit(f"missing diagnostic for {kw}")
    print("replayed successful and failing runs, both contenders won")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("vm", type=lambda path: Path(path).resolve())
    parser.add_argument("--only", choices=("live", "closed"))
    parser.add_argument("--records", type=Path, default=Path("peer-observations"))
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as directory:
        work = Path(directory)
        ENV["HOME"] = directory
        about = 'io:format("~s ~s ~s",[code:root_dir(),erlang:system_info(otp_release),erlang:system_info(version)]),halt().'
        otp, release, version = subprocess.check_output(
            ["erl", "+S", "1", "-noshell", "-eval", about], cwd=work, env=ENV, text=True
        ).splitlines()[-1].rsplit(" ", 2)
        subprocess.run(["erlc", "+strip_types", "-o", work, HERE / "closed_peer.erl",
                        HERE / "clock_probe.erl"], cwd=work, env=ENV, check=True)
        if args.only != "closed":
            live(args, work, Path(otp))
        if args.only != "live":
            closed(args, work, Path(otp), release, version)


if __name__ == "__main__":
    main()
