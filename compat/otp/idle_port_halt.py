#!/usr/bin/env python3
"""I9. Compare halt with an idle port on OTP and the VM. VM=path ./idle_port_halt.py [1 8 56]"""
import os
from pathlib import Path
import subprocess
import sys
import tempfile

source = Path(__file__).resolve().with_suffix(".erl")
vm = Path(os.environ["VM"]).resolve()
schedulers = sys.argv[1:] or ["1"]


def check(name, command):
    try:
        result = subprocess.run(command, cwd=work, stdin=subprocess.DEVNULL, capture_output=True, timeout=5)
    except subprocess.TimeoutExpired:
        sys.exit(f"{name}: halt timed out")
    if result.returncode != 3 or result.stdout or result.stderr:
        sys.exit(f"{name}: expected silent exit 3, got {result.returncode}, "
                 f"{len(result.stdout)} stdout bytes, {len(result.stderr)} stderr bytes")
    print(f"{name}: silent exit 3")


with tempfile.TemporaryDirectory() as work:
    subprocess.run(["erlc", "-o", work, source], check=True)
    erl = ["erl", "+S", "1:1", "-noshell"]
    ebin = subprocess.check_output(erl + ["-eval", "io:put_chars(code:lib_dir(erts, ebin)), halt()."], text=True)
    check("OTP", erl + ["-pa", work, "-s", source.stem, "start"])
    # Starting OTP on the VM would introduce timers that can rescue a sleeping host.
    for n in schedulers:
        check(f"VM --schedulers {n}", [vm, "--schedulers", n, "-pa", work, "-pa", ebin, source.stem])
