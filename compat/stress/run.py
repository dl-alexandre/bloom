#!/usr/bin/env python3
"""Runs stress.erl on the OTP on PATH and on this VM, and compares what they print, line by line.

    VM=path run.py --seeds 1-20 --schedulers 1,2,4,8 [--jit on,off] [--size 100] [--jobs 4] [--tests a,b] [--repeat 3] [--budget 7]

The VM is not asked twice: a line that differs, a crash or a run that does not end is a failure. Exits 1 if there is one."""
import argparse, concurrent.futures, glob, os, subprocess, sys, tempfile, time
here = os.path.dirname(os.path.abspath(__file__))
a = argparse.ArgumentParser()
a.add_argument("--seeds", default="1-4"); a.add_argument("--schedulers", default="1,4"); a.add_argument("--jit", default="off"); a.add_argument("--size", default="60")
a.add_argument("--jobs", type=int, default=4); a.add_argument("--tests"); a.add_argument("--repeat", type=int, default=1); a.add_argument("--budget"); a.add_argument("--limit", type=int, default=300); a.add_argument("--heap")
o = a.parse_args()
vm = os.path.abspath(os.environ["VM"])
work = tempfile.mkdtemp(prefix="stress-")
about = subprocess.run(["erl", "-noshell", "-eval", '[{ok,_} = compile:file(F, [{outdir, "."}]) || F <- filelib:wildcard("%s/*.erl")], io:format("~s ~s ~s", [code:lib_dir(), erlang:system_info(otp_release), erlang:system_info(version)]), halt().' % here], cwd=work, stdout=subprocess.PIPE).stdout.decode().split()
lib, release, version = about[-3:]
root = os.path.dirname(lib)
first, last = (int(x) for x in (o.seeds.split("-") * 2)[:2])
def env(seed, **more):
    e = {**os.environ, "SEEDS": str(seed), "SIZE": o.size, "ERL_CRASH_DUMP": "/dev/null", "ROOTDIR": root, "BINDIR": f"{root}/erts-{version}/bin", "EMU": "beam", "PROGNAME": "erl", **more}
    if o.tests: e["TESTS"] = o.tests
    return e
call = ["-noshell", "-kernel", "logger_level", "none", "-pa", work, "-eval", "stress:main(), halt()."]
def run(command, e):
    began = time.time()
    try: r = subprocess.run(command, env=e, cwd=work, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=o.limit); return r.stdout.decode(errors="replace"), r.returncode, time.time() - began
    except subprocess.TimeoutExpired as x: return (x.stdout or b"").decode(errors="replace"), "no end", o.limit
def lines(text): return [l.rstrip("\r") for l in text.split("\n") if l.startswith("{")]
def compare(seed):
    again = -1; took = 0
    # Rarely OTP itself does not find a row that a process has just inserted in a list of rows, or does not keep something else that must hold. Then it is asked again.
    for again in range(4):
        said, code, t = run(["erl", *call], env(seed)); took += t
        expected = lines(said)
        if code == 0 and not any("failed" in l or "no_end" in l for l in expected): break
    if again: print(f"seed {seed}: OTP itself was asked {again + 1} times", flush=True)
    found = []; count = 0; spent = {}
    if code != 0 or any("failed" in l or "no_end" in l for l in expected): found.append(f"OTP itself, seed {seed}: {code}\n" + "\n".join(l for l in said.split("\n") if "failed" in l or not l.startswith("{"))[:2000])
    flags = [x for n in ("budget", "heap") if getattr(o, n) for x in ("--" + n, getattr(o, n))]
    for n in o.schedulers.split(","):
        for jit in o.jit.split(","):
            for _ in range(o.repeat):
                text, code, t = run([vm, *flags, "--", "-root", root, "-bindir", f"{root}/erts-{version}/bin", "-progname", "erl", "--", "-home", os.environ["HOME"], "--", *call], env(seed, BLOOM_SCHEDULERS=n, BLOOM_JIT=jit))
                got = lines(text); count += len(expected); spent[n] = spent.get(n, 0) + t
                if got != expected or code != 0:
                    wrong = [f"    OTP  {x[:200]}\n    here {y[:400]}" for x, y in zip(expected, got) if x != y]
                    rest = "\n".join(l for l in text.split("\n") if not l.startswith("{"))[-1500:]
                    found.append(f"seed {seed}, {n} schedulers, jit {jit}: exit {code}, {len(got)} of {len(expected)} lines\n" + "\n".join(wrong[:5]) + ("\n" + rest if rest.strip() else ""))
    return seed, count, found, took, spent
total = 0; bad = 0; otp = 0; own = {}
with concurrent.futures.ThreadPoolExecutor(o.jobs) as pool:
    for seed, count, found, took, spent in pool.map(compare, range(first, last + 1)):
        total += count; bad += len(found); otp += took
        for k, v in spent.items(): own[k] = own.get(k, 0) + v
        for f in found: print(f, flush=True)
print(f"OTP {release}: {total} results of {last - first + 1} seeds on {o.schedulers} schedulers, jit {o.jit}: {bad} runs differ. Seconds: OTP {otp:.0f}, " + ", ".join(f"{k}: {v:.0f}" for k, v in own.items()))
sys.exit(1 if bad else 0)
