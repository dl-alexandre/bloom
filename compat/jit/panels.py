#!/usr/bin/env python3
"""Run with VM set to the runtime executable. Requires Elixir on PATH."""
import os
from pathlib import Path
import re
import subprocess
import tempfile

here = Path(__file__).resolve().parent
vm = Path(os.environ["VM"]).resolve()


def run(cwd, args, **env):
    p = subprocess.run(args, cwd=cwd, env={**os.environ, **env}, capture_output=True,
                       text=True, timeout=120)
    if p.returncode:
        raise RuntimeError((p.returncode, p.stdout[-500:], p.stderr[-500:]))
    return p.stdout, p.stderr


with tempfile.TemporaryDirectory() as folder:
    work = Path(folder)
    otp = work / "otp"
    root, _ = run(work, ["erl", "+S", "1", "-noshell", "-eval",
                         "io:put_chars(code:root_dir()),halt()."])
    run(work, [here.parents[1] / "scripts/otp.sh", root, vm, otp])
    run(work, ["elixirc", here / "panels.ex"])
    for n in (1, 4):
        flags = f"+S {n}:{n} +A 1 +SDcpu 1 +SDio 1 +sbwt none"
        results = {}
        for times in (1, 81):
            cmd = ["elixir", "-pa", folder, "-e", f"Panel.compare({times})"]
            expected, _ = run(work, cmd, ERL_FLAGS=flags)
            assert "writer ok" in expected and f"append_eq {8*times}\n" in expected
            for mode in (["off", "on", "check"] if times == 1 else ["on"]):
                got, stats = run(work, cmd, BLOOM_JIT=mode, BLOOM_JIT_STATS="1",
                                 ERL_FLAGS=flags, BLOOM_SCHEDULERS=str(n),
                                 PATH=str(otp / "bin") + os.pathsep + os.environ["PATH"])
                assert got == expected, (n, times, mode, got, expected)
                if mode != "off":
                    entries = int(re.search(r"entered (\d+) times", stats)[1])
                    assert entries > 0
                    if mode == "on":
                        results[times] = entries
        extra = results[81] - results[1]
        print(n, "schedulers,", extra, "extra native entries for", 80 * 3072, "comparisons")
        # One return to the runtime per comparison loses the compiled filter.
        assert extra < 80 * 3072 // 10
