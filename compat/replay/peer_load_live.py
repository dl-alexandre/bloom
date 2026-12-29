#!/usr/bin/env python3
"""I7 I9. Opt-in stock control, or offline comparison with saved loaded rows."""
import argparse
from collections import Counter
from pathlib import Path
import subprocess
import sys
import tempfile

from peer_load import installation
from run import HERE, ROW, call

ONLINE = (1, 2, 8)
HEADER = b"online\tmode\tattempt\ttransfer\tfirst\tsecond"
LOAD = "Load = [spawn_link(fun load/0) || _ <- lists:seq(1, N)],"
FIELDS = {b"data", b"closed", b"absent", b"unexpected", b"failed"}


def unloaded(source):
    if source.count(LOAD) != 1:
        raise ValueError("unexpected closed_peer load setup")
    return source.replace(LOAD, "Load = [spawn_link(fun load/0) || _ <- lists:seq(1, 0)],")


def validate(rows, n):
    indices = [(str(n).encode(), mode, str(i).encode())
               for mode in (b"direct", b"poll") for i in range(1, 301)]
    if [row[:3] for row in rows] != indices:
        raise ValueError(f"+S {n} expected 300 consecutive rows per mode at this scheduler count")
    for _, _, _, status, first, second in rows:
        if status not in (b"ok", b"failed") or first not in FIELDS or second not in FIELDS:
            raise ValueError("unknown stock observation")
    return rows


def read(path, n):
    header, *lines = path.read_bytes().splitlines()
    if header != HEADER:
        raise ValueError("wrong stock header")
    return validate([tuple(line.split(b"\t")) for line in lines], n)


def verdict(rows, mode):
    counts = Counter(row[3:] for row in rows if row[1] == mode)
    wins = counts.pop((b"ok", b"data", b"closed"), 0)
    return wins, counts, wins >= 225 and all(state != b"ok" for state, _, _ in counts)


def collect(path, n):
    if path.exists():
        raise FileExistsError(path)
    path.parent.mkdir(parents=True, exist_ok=True)
    with tempfile.TemporaryDirectory() as directory:
        work = Path(directory)
        root, _, _ = installation(work)
        env = {"HOME": directory}
        probe = work / "closed_peer.erl"
        probe.write_text(unloaded((HERE / probe.name).read_text()))
        call([root / "bin/erlc", "+strip_types", "-o", work, probe], work, env, timeout=30).check_returncode()
        cmd = [root / "bin/erl", "+S", f"{n}:{n}", "-noshell", "-pa", work, "-s", "closed_peer", "run"]
        p = call(cmd, work, env, timeout=180)
        p.check_returncode()
        rows = validate(ROW.findall(p.stdout.replace(b"\r", b"")), n)
        with path.open("xb") as f:
            f.write(HEADER + b"\n")
            for row in rows:
                f.write(b"\t".join(row) + b"\n")


def report(path, n):
    rows = read(path, n)
    passed = True
    for mode in (b"direct", b"poll"):
        wins, counts, ok = verdict(rows, mode)
        print(f"{path.name} {mode.decode()} {wins}/300 ordered, other outcomes {dict(counts)}, pass={ok}")
        passed &= ok
    return passed


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--records", required=True, type=Path, help="stock controls without load")
    action = parser.add_mutually_exclusive_group(required=True)
    action.add_argument("--collect", type=int, choices=ONLINE, help="run one missing stock control")
    action.add_argument("--loaded", type=Path, help="offline only, original run.py stock TSV directory")
    args = parser.parse_args()
    passed = True
    for n in ONLINE:
        control = args.records / f"stock-unloaded-{n}.tsv"
        if args.loaded:
            passed &= report(args.loaded / f"stock-{n}.tsv", n)
            passed &= report(control, n)
        elif n == args.collect:
            collect(control, n)
            passed &= report(control, n)
    return 0 if passed else 1


if __name__ == "__main__":
    try:
        raise SystemExit(main())
    except (ValueError, OSError, subprocess.SubprocessError) as exc:
        print(f"stock peer load check failed: {exc}", file=sys.stderr)
        raise SystemExit(2) from exc
