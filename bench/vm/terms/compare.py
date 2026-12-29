#!/usr/bin/env python3
"""Times tm_bench on two builds of the VM, in turns, and prints the median of each program and how the two relate.

    compare.py BASE NEW [RUNS] [ONLY]     RUNS defaults to 5. ONLY is a list of programs, with commas.
    OTP=28|29                             which release's libraries (default 28)

The load of the computer is noted before every run. A run that starts above LOAD_MOST (default 6.0 on 8 cores) waits, up to
five minutes, for it to come down.
"""
import os, re, statistics, subprocess, sys, time
HERE = os.path.dirname(os.path.abspath(__file__))
sys.path.insert(0, os.path.join(HERE, "../../../scripts"))
from gate import gate
def load(): return os.getloadavg()[0]
def main():
    gate()
    base, new = sys.argv[1], sys.argv[2]
    runs = int(sys.argv[3]) if len(sys.argv) > 3 else 5
    env = {**os.environ, "ERL_CRASH_DUMP": "/dev/null"}
    if len(sys.argv) > 4: env["ONLY"] = sys.argv[4]
    most = float(os.environ.get("LOAD_MOST", "6.0"))
    times, answers, loads = {}, {}, []
    for i in range(runs):
        for side, vm in (("base", base), ("new", new)) if i % 2 == 0 else (("new", new), ("base", base)):
            waited = 0
            while load() > most and waited < 300: time.sleep(5); waited += 5
            loads.append(load())
            said = subprocess.run([os.path.join(HERE, "run.sh"), os.environ.get("OTP", "28"), vm, "tm_bench", "start"], stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, env=env).stdout.decode()
            for name, us, answer in re.findall(r"^\{(\w+),(\d+),(-?\d+)\}", said, re.M):
                times.setdefault(name, {}).setdefault(side, []).append(int(us))
                if answers.setdefault(name, answer) != answer: sys.exit(f"{name}: {side} answers {answer}, another {answers[name]}")
    print(f"{runs} runs of each in turns, OTP {os.environ.get('OTP', '28')}. Load (1 min) before the runs: least {min(loads):.2f}, median {statistics.median(loads):.2f}, most {max(loads):.2f}")
    print(f"{'program':22}{'base us':>10}{'new us':>10}{'base/new':>10}{'spread':>9}")
    ratios = []
    for name, by in times.items():
        b, n = statistics.median(by["base"]), statistics.median(by["new"])
        spread = max(max(by[s]) / max(1, min(by[s])) for s in by)
        ratios.append(b / max(n, 1))
        print(f"{name:22}{round(b):>10}{round(n):>10}{b / max(n, 1):>10.2f}{spread:>9.2f}")
    print(f"{'geometric mean':22}{'':>10}{'':>10}{statistics.geometric_mean(ratios):>10.2f}")
if __name__ == "__main__": main()
