#!/usr/bin/env python3
"""I13. Compare every answer for seeded map pairs with stock and check reductions."""
import os
from pathlib import Path
import re
import subprocess
import tempfile


def run(args, **env):
    p = subprocess.run(args, cwd=work, env={**os.environ, **env}, capture_output=True)
    if p.returncode:
        raise RuntimeError((p.returncode, p.stdout[-300:], p.stderr[-300:]))
    return p.stdout.splitlines(), p.stderr


with tempfile.TemporaryDirectory() as work:
    source = Path(__file__).resolve().with_suffix(".erl")
    run(["erlc", "+deterministic", str(source)])
    info = 'io:format("~s ~s~n",[erlang:system_info(otp_release),erlang:system_info(version)]),'
    expected, _ = run(["erl", "-noshell", "-eval", info + "map_order:start(),halt()."])
    version = expected.pop(0).decode().split()
    assert len(expected) == 100000
    spent = None
    for mode in ("off", "on", "check"):
        cmd = [os.path.abspath(os.environ["VM"]), "-pa", work, "--otp", *version, "--stats", "map_order"]
        actual, stats = run(cmd, BLOOM_JIT=mode, BLOOM_JIT_STATS="1")
        assert actual.pop() == b"result 0" and len(actual) == len(expected)
        if mode != "off":
            assert re.search(rb"entered [1-9]\d* times", stats)
        reductions = int(re.search(rb"(\d+) reductions", stats)[1])
        assert spent is None or reductions == spent, (spent, reductions)
        spent = reductions
        wrong = [(i, x, y) for i, (x, y) in enumerate(zip(expected, actual)) if x != y]
        print(mode, len(actual), reductions, len(wrong), "differences", flush=True)
        assert not wrong, wrong[:2]
