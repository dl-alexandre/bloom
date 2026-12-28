#!/usr/bin/env python3
"""Run the three JIT modes against the same input. Set VM and put OTP on PATH.

    python3 compat/jit/hot_matrix.py differential
    python3 compat/jit/hot_matrix.py reload
    python3 compat/jit/hot_matrix.py hostile
    python3 compat/jit/hot_matrix.py otp

The regular scripts keep their defaults. See also hot_paths.py and hot_reload.py.
"""
import os
import pathlib
import subprocess
import sys

here = pathlib.Path(__file__).resolve().parent
os.environ["ERL_COMPILER_OPTIONS"] = "deterministic"
modes = ("off", "on", "check")
test, = sys.argv[1:]
if test == "otp":
    program = here.parent / "otp" / "compare.py"
    args = "tables binaries binary streams lists maps terms traces expressions".split()
else:
    program = here / f"{test}.py"
    args = {"differential": ["--modules", "110", "--jobs", "6"],
            "hostile": ["--copies", "1500", "--jobs", "7"],
            "reload": ["--versions", "30"]}[test]
    if test != "reload":
        modes = ("on",)
failed = False
for mode in modes:
    print(test, mode, flush=True)
    env = {**os.environ, "BLOOM_JIT": mode, "HOT_MATRIX": "1"}
    done = subprocess.run([sys.executable, program, *args], env=env)
    failed |= done.returncode != 0
sys.exit(int(failed))
