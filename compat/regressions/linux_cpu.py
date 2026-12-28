#!/usr/bin/env python3
"""Compare the two Linux CPU answers with erl, including the order of every pair.

    python3 compat/regressions/linux_cpu.py path/to/vm [path/to/otp/bin]
"""
import os
from pathlib import Path
import subprocess
import sys
import tempfile

from run import ABOUT, ENV

PROBE = """-module(cpu_probe).
-export([start/0]).
start() ->
    erlang:display({erlang:system_info(cpu_quota),
                    erlang:system_info(decentralized_counter_groups_map)}),
    ok.
"""


def compare(vm, tools, work):
    def run(*args):
        return subprocess.run(args, env=ENV, check=True, stdout=subprocess.PIPE, timeout=30).stdout

    erl = tools / "erl"
    source = work / "cpu_probe.erl"
    source.write_text(PROBE)
    run(tools / "erlc", "+strip_types", "-o", work, source)
    _, release, version = run(erl, "-noshell", "-eval", ABOUT).decode().rsplit(" ", 2)
    cpus = sorted(os.sched_getaffinity(0))
    cases = [
        (None, []), (None, ["+S", "1"]), (None, ["+S", "3:1"]),
        (None, ["+S", "8:2", "+dcg5"]), (None, ["+SP", "10:5"]),
        (None, ["+S", ":1"]), (None, ["+S", "7:2", "+SP", "50:50"]),
        (None, ["+dcg1"]),
        (None, ["+ssrct"]), (cpus[-1:], []), (cpus[::2], ["+S", "3:1"]),
        (cpus[:1] + cpus[1::2], ["+S", "7:1"]),
        (sorted(set(cpus[:3] + cpus[-3:])), ["+S", "2:1"]),
    ]
    for mask, flags in cases:
        prefix = ["taskset", "-c", ",".join(map(str, mask))] if mask else []
        expected = run(*prefix, erl, *flags, "-noshell", "-pa", work, "-eval", "cpu_probe:start(), halt().")
        actual = run(*prefix, vm, *flags, "-pa", work, "--otp", release, version, "cpu_probe")
        # erlang:display uses CRLF on some OTP builds, as in run.py.
        expected = expected.replace(b"\r\n", b"\n")
        if not expected.startswith(b"{") or actual != expected + b"result ok\n":
            sys.exit(f"OTP {release} {flags} affinity {mask}:\n  erl {expected!r}\n  VM  {actual!r}")
    print(f"OTP {release}: {len(cases)} CPU probes match")


if __name__ == "__main__":
    with tempfile.TemporaryDirectory() as temp:
        compare(sys.argv[1], Path(sys.argv[2] if len(sys.argv) > 2 else ""), Path(temp))
