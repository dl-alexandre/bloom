#!/usr/bin/env python3
"""Times OTP's compiler compiling modules of stdlib on two builds of the VM, in turns.

    compile_compare.py BASE NEW [RUNS] [MODULES]   RUNS defaults to 5, MODULES to lists,gen_server,erl_scan,maps,string
    OTP=28|29                                      which release (default 28)

Every module is one run of the VM. Prints the median wall and CPU (user + system) seconds of each, how the two builds
relate, and whether both wrote the same .beam files. The load is noted before every run, and a run that would start
above LOAD_MOST (default 6.0 on 8 cores) waits, up to five minutes, for it to come down.
"""
import filecmp, os, resource, shutil, statistics, subprocess, sys, time
HERE = os.path.dirname(os.path.abspath(__file__))
WORK = os.environ.get("WORK", os.path.join(os.environ.get("TMPDIR", "/tmp"), "vm-terms"))
sys.path.insert(0, os.path.join(HERE, "../../../scripts"))
from gate import gate
def load(): return os.getloadavg()[0]
def main():
    gate()
    base, new = sys.argv[1], sys.argv[2]
    runs = int(sys.argv[3]) if len(sys.argv) > 3 else 5
    modules = (sys.argv[4] if len(sys.argv) > 4 else "lists,gen_server,erl_scan,maps,string").split(",")
    otp = os.environ.get("OTP", "28")
    most = float(os.environ.get("LOAD_MOST", "6.0"))
    wall, cpu, loads = {}, {}, []
    dirs = {side: os.path.join(WORK, f"compiled-{otp}-{side}") for side in ("base", "new")}
    for d in dirs.values(): shutil.rmtree(d, ignore_errors=True)
    for i in range(runs):
        for m in modules:
            for side, vm in (("base", base), ("new", new)) if i % 2 == 0 else (("new", new), ("base", base)):
                waited = 0
                while load() > most and waited < 300: time.sleep(5); waited += 5
                loads.append(load())
                before = resource.getrusage(resource.RUSAGE_CHILDREN)
                t = time.time()
                said = subprocess.run([os.path.join(HERE, "compile.sh"), otp, vm, dirs[side], m], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL).stdout.decode().strip()
                t = time.time() - t
                after = resource.getrusage(resource.RUSAGE_CHILDREN)
                if said != "[]": sys.exit(f"{m} on {side}: {said[:300]}")
                wall.setdefault(m, {}).setdefault(side, []).append(t)
                cpu.setdefault(m, {}).setdefault(side, []).append(after.ru_utime + after.ru_stime - before.ru_utime - before.ru_stime)
    print(f"{runs} runs of each in turns, OTP {otp}. Load (1 min) before the runs: least {min(loads):.2f}, median {statistics.median(loads):.2f}, most {max(loads):.2f}")
    print(f"{'module':<12} {'base wall':>9} {'new wall':>9} {'base/new':>8}   {'base cpu':>8} {'new cpu':>8} {'base/new':>8}   same .beam")
    med = statistics.median
    sums = [0.0] * 4
    for m in modules:
        row = [med(wall[m]["base"]), med(wall[m]["new"]), med(cpu[m]["base"]), med(cpu[m]["new"])]
        sums = [a + b for a, b in zip(sums, row)]
        same = filecmp.cmp(os.path.join(dirs["base"], m + ".beam"), os.path.join(dirs["new"], m + ".beam"), shallow=False)
        print(f"{m:<12} {row[0]:>9.3f} {row[1]:>9.3f} {row[0] / row[1]:>8.2f}   {row[2]:>8.3f} {row[3]:>8.3f} {row[2] / row[3]:>8.2f}   {'yes' if same else 'NO'}")
    print(f"{'all':<12} {sums[0]:>9.3f} {sums[1]:>9.3f} {sums[0] / sums[1]:>8.2f}   {sums[2]:>8.3f} {sums[3]:>8.3f} {sums[2] / sums[3]:>8.2f}")
main()
