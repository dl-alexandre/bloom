#!/usr/bin/env python3
"""I9 I13. Check CLI replay selection and its defaults with one and four schedulers."""
import argparse
from pathlib import Path
import re
import subprocess
import tempfile

from multi import HERE, MASK, require, verify
from run import ENV, call


def check(vm, work):
    env = dict(ENV, HOME=str(work))
    subprocess.run(["erlc", "+strip_types", "-o", work, HERE / "default_probe.erl"],
                   cwd=work, env=env, check=True)

    def probe(flags, switch=None, seed=None, *, trace="1", refusal=None, **options):
        # ENV excludes inherited BLEAM_* controls except BLEAM_JIT=off.
        inputs = dict(env)
        if trace is not None:
            inputs["BLEAM_REPLAY_TRACE"] = trace
        if switch is not None:
            inputs["BLEAM_REPLAY_MULTI"] = switch
        if seed is not None:
            inputs["BLEAM_REPLAY_SEED"] = str(seed)
        cmd = [vm, "-pa", work, "--budget", "7", *flags, "default_probe", "start"]
        p = call(cmd, work, {**inputs, **options}, timeout=30)
        case = f"{flags} multi={switch} seed={seed} trace={trace} {options}"
        lines = p.stderr.splitlines()
        if refusal:
            require(p.returncode == 2 and not p.stdout and len(lines) == 1 and refusal in lines[0],
                    f"{case} expected refusal {refusal!r}, got {p.returncode} {p.stderr[-500:]!r}")
            return
        result = re.fullmatch(rb"result\s+\{(\d+),\s*(\d+)\}", p.stdout.strip())
        require(p.returncode == 0 and result,
                f"{case} got {p.returncode} {p.stdout[:100]!r} {p.stderr[-500:]!r}")
        return tuple(map(int, result.groups())), p.stdout, p.stderr

    one = ["--schedulers", "1"]
    four = ["--schedulers", "4"]
    for flags, count in ((one, 1), (four, 4)):
        # Trace alone cannot enable replay. Ordinary online counts may reflect a CPU quota.
        ordinary = probe(flags, trace=None)
        (total, online), _, err = ordinary
        require(total == count and 1 <= online <= total and not err,
                f"ordinary {flags} got {total}/{online} {err[-300:]!r}")
        for switch in (None, "0"):
            require(probe(flags, switch) == ordinary, f"ordinary {flags} changed with multi={switch}")

    # Legacy settings should select the same replay. New names win on conflict.
    reference = probe(one, seed=4)
    require(probe(one, trace=None, BLOOM_REPLAY_SEED="4", BLOOM_REPLAY_TRACE="1") == reference,
            "legacy seed or trace setting ignored")
    require(probe(one, seed=4, BLOOM_REPLAY_SEED="1", BLOOM_REPLAY_TRACE="0") == reference,
            "deprecated setting overrode a new setting")
    probe(four, trace=None, BLOOM_REPLAY_MULTI="2", refusal=b"expected 0 or 1 for BLEAM_REPLAY_MULTI")

    schedules = set()
    for seed in (0, 1, 4):
        single = probe(one, seed=seed)
        require(single == probe(one, "0", seed), f"multi=0 changed single replay seed={seed}")
        counts, _, err = single
        lines = err.splitlines()
        turns = lines[1:-1]
        require(counts == (1, 1) and turns
                and lines[0] == f"replay v1 seed={seed} external=closed advance=next".encode()
                and all(t.startswith(f"turn={i} pid=".encode()) and b" runnable=" in t
                        for i, t in enumerate(turns, 1))
                and lines[-1].startswith(f"replay seed={seed} turns={len(turns)} ".encode()),
                f"wrong single replay seed={seed} {err[-300:]!r}")
        schedules.add(tuple(turns))
        for switch in (None, "0"):
            probe(four, switch, seed, refusal=b"one scheduler")
    require(len(schedules) > 1, "single replay seed never changed a turn")

    # A switch alone opts in. Compare the full record before checking its visits and digest.
    default = probe(four, "1")
    require(default == probe(four, "1", 0), "omitted multi seed differs from zero")
    counts, out, quiet = probe(four, "1", trace=None)
    traced = default[2].splitlines()
    require((counts, out) == default[:2] and traced and quiet.splitlines() == [traced[0], traced[-1]],
            "multi switch alone should emit just the same header and summary")
    for run, seed, online in ((default, 0, 4), (probe(["+S", "4:2"], "1", MASK), MASK, 2)):
        counts, _, err = run
        lines = err.splitlines()
        header = f"replay multi-v1 seed={seed} schedulers=4 online={online} external=closed advance=next"
        require(counts == (4, online) and lines and lines[0] == header.encode(),
                f"wrong multi configuration {counts} {lines[:1]!r}")
        turns = verify(lines, seed, 4, 7)
        require({seat for _, seat, _, _ in turns} == set(range(1, online + 1)),
                f"turns disagree with online schedulers seed={seed}")

    # Exercise paths that multi.py's always-seeded runner cannot reach or does not cover.
    probe(four, "2", refusal=b"expected 0 or 1 for BLEAM_REPLAY_MULTI")
    probe([], "1", BLEAM_SCHEDULERS="4", refusal=b"requires closed")
    probe(["+S", ":4"], "1", refusal=b"requires closed")
    probe(["+S", "4:5"], "1", refusal=b"usage:")
    probe(four, "1", MASK + 1, refusal=b"expected unsigned seed")
    probe(four, "1", trace="2", refusal=b"0 or 1 for trace")
    probe(four, "1", BLEAM_REPLAY_EXTERNAL="other", refusal=b"closed or live")
    print("ordinary, single and opt-in multi replay defaults passed")


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("vm", type=lambda p: Path(p).resolve())
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as directory:
        check(args.vm, Path(directory))
