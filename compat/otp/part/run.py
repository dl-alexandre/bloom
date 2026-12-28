"""I7, I9. What happens in the middle of a halt: libraries being loaded, drivers, last callbacks. VM=path python3 run.py [case ...]"""
import os, subprocess, sys, tempfile
from pathlib import Path

here = Path(__file__).resolve().parent
vm = Path(os.environ["VM"]).resolve()
root, release, version = subprocess.check_output(["erl", "-noshell", "-eval",
    'io:format("~n~s ~s ~s~n",[code:root_dir(), erlang:system_info(otp_release), erlang:system_info(version)]),halt().'],
    text=True).splitlines()[-1].split()
root = Path(root)
paths = [a for n in ("erts", "kernel", "stdlib") for a in ("-pa", str(next(root.glob(f"lib/{n}-*/ebin"))))]
# Status and lines. Stock first; where it cannot end in time or has no say, only Bloom's answer is fixed.
cases = {"first": (7, ["answered", "on_halt"]), "flush": (7, ["answered", "on_halt"]), "timeout": (255, []),
         "dump": (1, ["answered"]), "driver": (0, ["answered"]), "reload": (7, ["answered", "answered"]),
         "during": (7, ["on_halt", "late_loaded", "late_on_halt"]),
         "late": (7, ["on_halt", "late_loaded", "late_on_halt"]), "emergency": (1, ["cleared"]), "gone": (7, [])}
# Stock loads a library while all else stands still, so its halt cannot begin until the load is over.
# Nor does it run a turn that begins to load after the halt, so `late` cannot be asked of it.
own_only = {"timeout", "late"}
env = dict(os.environ, ERL_CRASH_DUMP_BYTES="0", ERL_CRASH_DUMP_SECONDS="1", ERL_FLAGS="")
many = os.environ.get("SCHEDULERS", "4")
bad = 0
with tempfile.TemporaryDirectory() as d:
    subprocess.run(["erlc", "+deterministic", here / "part.erl", here / "late.erl", here / "slow.erl"], cwd=d, check=True)
    for name, sources in (("part", ["part.c", "driver.c"]), ("late", ["late.c"]), ("slow", ["slow.c"])):
        subprocess.run(["cc", "-pthread", "-shared", "-fPIC", f"-I{root}/usr/include",
                        *[here / s for s in sources], "-o", f"{name}.so"], cwd=d, check=True)
    # `gone` races for a few instructions. It only fails where closing a process has been slowed down by hand, so it runs when asked for.
    for entry in sys.argv[1:] or [c for c in cases if c != "gone"]:
        status, lines = cases[entry]
        for side, command in (("OTP", ["erl", "+S", f"{many}:{many}", "-noshell", "-pa", ".", "-s", "part", entry]),
                              ("VM", [vm, "--schedulers", many, "--otp", release, version, "-pa", ".", *paths, "part", entry])):
            if side == "OTP" and (entry in own_only):
                continue
            if side == "OTP" and entry == "driver":
                command += ["-s", "init", "stop"]
            # The turn of `late` can end before it gets to load. Ask until it has loaded.
            for _ in range(40 if entry == "late" else 1):
                Path(d, "late_told").unlink(missing_ok=True)
                try:
                    p = subprocess.run(command, cwd=d, env=env, stdin=subprocess.DEVNULL, capture_output=True, text=True, timeout=120 if entry == "gone" else 10)
                except subprocess.TimeoutExpired:
                    p = None
                    break
                said = [line for line in p.stdout.splitlines() if line in
                        {"answered", "on_halt", "late_loaded", "late_on_halt", "cleared"} or line.startswith("{stale")]
                if entry != "late" or "late_loaded" in said:
                    break
            if p is None:
                print(side, entry, "timed out", flush=True)
                bad += 1
                continue
            print(side, entry, p.returncode, said, (p.stderr.strip() or p.stdout.strip())[:300], flush=True)
            # Stock halts while the slow library is still loading. Here the halt callbacks wait for it, so only the lines count.
            if entry == "during":
                said, lines = sorted(said), sorted(lines)
            # And its dump may or may not leave the loader time to hear from its helper.
            if entry == "dump" and side == "OTP":
                said = lines
            bad += (p.returncode, said) != (status, lines)
raise SystemExit(bool(bad))
