#!/usr/bin/env python3
"""Literals that are given back: runs the programs here on the OTP on PATH and on this project's VM, started by OTP's own
erlexec on an installation that scripts/otp.sh has made.

    python3 compat/literals/run.py             builds the VM first
    VM=path python3 compat/literals/run.py     with a VM that is already built

holders.erl and holders_purged.erl must print what they print on OTP, with compiled code off, on and checked and with 1, 4
and 8 schedulers. storage.erl and storage_modules.erl print what the literals take, which must stay within twice of what
they take on OTP. holders_purged.erl holds constants of the versions of purged_constants.erl.
MODES=off:1,on:8 picks some of the ways to run it. A C compiler builds the native functions.
Exits 1 if something is wrong.
"""
import concurrent.futures, glob, os, shutil, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..", "..")
ENV = {**os.environ, "ERL_CRASH_DUMP": "/dev/null"}
MODES = os.environ.get("MODES", "off:1,on:1,check:1,off:4,on:4,check:4,off:8,on:8,check:8")
PROGRAMS = os.environ.get("PROGRAMS", "holders,holders_purged,storage,storage_modules").split(",")


def installed():
    """The directory of the OTP on PATH."""
    return subprocess.run(["erl", "-noshell", "-eval", 'io:format("~s", [code:root_dir()]), halt().'], env=ENV, stdout=subprocess.PIPE, check=True).stdout.decode()


def build(work, otp):
    """Compiles the programs and the native functions."""
    out = os.path.join(work, "ebin")
    os.mkdir(out)
    sources = [os.path.join(HERE, f) for f in os.listdir(HERE) if f.endswith(".erl") and f != "purged_constants.erl"]
    subprocess.run(["erlc", "-o", out, *sources], env=ENV, check=True)
    for v in range(1, 7):
        version = os.path.join(out, f"v{v}")
        os.mkdir(version)
        subprocess.run(["erlc", f"-DV={v}", "-o", version, os.path.join(HERE, "purged_constants.erl")], env=ENV, check=True)
    subprocess.run(["erl", "-noshell", "-pa", out, "-run", "storage_modules", "versions", out], env=ENV, check=True)
    include = glob.glob(os.path.join(otp, "erts-*", "include"))[0]
    shared = ["-bundle", "-undefined", "dynamic_lookup"] if sys.platform == "darwin" else ["-shared"]
    subprocess.run([os.environ.get("CC", "cc"), "-O1", "-fPIC", *shared, "-I", include, os.path.join(HERE, "holders_nif.c"), "-o", os.path.join(out, "holders_nif.so")], check=True)
    return out


def run(erl, out, program, extra):
    env = {**ENV, **extra}
    try:
        done = subprocess.run([erl, "-noshell", "-pa", out, "-eval", f'{program}:start("{out}"), halt().'], env=env, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=600)
    except subprocess.TimeoutExpired:
        return ["has not ended"]
    lines = done.stdout.decode("latin1").replace("\r", "").rstrip("\n").split("\n")
    if done.returncode: lines.append(f"status {done.returncode}")
    return lines


def holders(want, got):
    if got == want: return []
    wrong = [f"  OTP  {a[:300]}\n  here {b[:300]}" for a, b in zip(want, got) if a != b]
    return wrong[:8] or [f"  OTP printed {len(want)} lines, here {len(got)}: {got[-1][:300]}"]


def storage(want, got):
    def samples(lines):
        return {(w[1], int(w[2])): int(w[3]) for w in (l.split() for l in lines) if w and w[0] == "bytes"}
    want, got = samples(want), samples(got)
    if not want or set(want) != set(got): return [f"  {len(got)} samples here, {len(want)} on OTP"]
    wrong = []
    for key, bytes in got.items():
        phase = key[0]
        # Twice what OTP takes. And no growth with the number of changes: a round takes a while, and with several schedulers
        # some values wait for it, but not thousands.
        if bytes > 2 * want[key]: wrong.append(f"  {key}: {bytes} bytes, more than twice the {want[key]} of OTP")
        if bytes > got[(phase, 0)] + 4_000_000: wrong.append(f"  {key}: {bytes} bytes, {bytes - got[(phase, 0)]} more than at the start")
    return wrong


def main():
    with tempfile.TemporaryDirectory(prefix="literals-") as work:
        vm = os.environ.get("VM")
        if not vm:
            vm = os.path.join(work, "vm")
            built = subprocess.run([os.path.join(ROOT, "scripts", "blood"), "--db", os.path.join(work, "db"), "build", "vm.cli.main", "--release", "-o", vm], cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            if built.returncode: sys.exit(built.stdout.decode())
        otp = installed()
        own = os.path.join(work, "otp")
        subprocess.run([os.path.join(ROOT, "scripts", "otp.sh"), otp, vm, own], check=True, stdout=subprocess.DEVNULL)
        out = build(work, otp)
        bad = False
        for program in PROGRAMS:
            check = {"holders": holders, "storage": storage}.get(program.split("_")[0], holders)
            want = run("erl", out, program, {})
            if want[-1] != "done": sys.exit(f"{program} did not finish on OTP: {want[-5:]}")
            def mode(m):
                jit, schedulers = m.split(":")
                got = run(os.path.join(own, "bin", "erl"), out, program, {"BLOOM_JIT": jit, "BLOOM_SCHEDULERS": schedulers})
                return m, got, check(want, got)
            with concurrent.futures.ThreadPoolExecutor(int(os.environ.get("AT_ONCE", "3"))) as pool:
                for m, got, wrong in pool.map(mode, MODES.split(",")):
                    print(f"{program} BLOOM_JIT={m.split(':')[0]} BLOOM_SCHEDULERS={m.split(':')[1]}: {'ok' if not wrong else 'WRONG'}")
                    for line in wrong: print(line)
                    bad = bad or bool(wrong)
                    if os.environ.get("SHOW"):
                        for line in got: print("    " + line)
            if os.environ.get("SHOW"):
                print(f"{program} on OTP:")
                for line in want: print("    " + line)
        sys.exit(bad)


if __name__ == "__main__": main()
