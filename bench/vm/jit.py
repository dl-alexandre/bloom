#!/usr/bin/env python3
"""Times sequential.erl on this project's VM with and without its own machine code, on other builds of it, and on the BEAM.

    VM=path [BASE=path] [TIER=path] bench/vm/jit.py [--runs 7] [--out results.tsv]

VM is built with `scripts/blood build vm.cli.main --opt 3 --lto full`, BASE the same from the source without the compiler. TIER is the
prototype that has a C compiler make the machine code; its cache is filled before the first timed run. One run of each machine after the
other, then again, in another order each time, so that a change of the load meets all of them. Every number is kept, with the load average.
"""
import argparse, os, random, re, statistics, subprocess, sys, tempfile, shutil

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "scripts"))
from gate import gate
EMU = os.environ.get("EMU_ERL") or os.path.join(ROOT, ".cache", "otp-emu", "otp_src_28.5", "bin", "erl")


def main():
    header = gate(mixed=True)
    a = argparse.ArgumentParser()
    a.add_argument("--runs", type=int, default=7)
    a.add_argument("--out")
    a = a.parse_args()
    work = tempfile.mkdtemp(prefix="bench-jit-")
    try:
        subprocess.run(["erlc", "-o", work, os.path.join(HERE, "sequential.erl")], check=True)
        env = {**{k: v for k, v in os.environ.items() if not k.startswith(("BLEAM_", "BLOOM_"))}, "ERL_CRASH_DUMP": "/dev/null", "BLEAM_NATIVE_CACHE": os.path.join(work, "cache")}
        # maps:get/2 is of this module of OTP, as in run.py.
        library = subprocess.run(["erl", "-noshell", "-eval", "io:put_chars(code:lib_dir()), halt()."], check=True, stdout=subprocess.PIPE).stdout.decode()
        paths = [x for d in sorted(os.listdir(library)) if d.startswith(("erts-", "kernel-", "stdlib-")) for x in ("-pa", os.path.join(library, d, "ebin"))]
        erl = ["-noshell", "-s", "sequential", "start", "-s", "init", "stop"]
        vm = lambda name: [os.path.abspath(os.environ[name]), *paths, "-pa", work, "--stats", "sequential"]
        machines = {"jit": (vm("VM"), {"BLEAM_JIT": "on"}), "interpreter": (vm("VM"), {})}
        if "BASE" in os.environ: machines["untouched"] = (vm("BASE"), {})
        if "TIER" in os.environ:
            machines["tier_c"] = (vm("TIER"), {"BLEAM_NATIVE": "all", "BLOOM_NATIVE": "all",
                                               "BLOOM_NATIVE_CACHE": env["BLEAM_NATIVE_CACHE"]})
        if os.path.exists(EMU): machines["beam_interpreter"] = (["env", "-u", "ROOTDIR", "-u", "BINDIR", EMU, *erl], {})
        machines["beam_jit"] = (["erl", *erl], {})

        def once(name):
            command, more = machines[name]
            with open(os.path.join(work, "said"), "w+") as out, open(os.path.join(work, "told"), "w+") as err:
                p = subprocess.Popen(command, cwd=work, env={**env, **more}, stdout=out, stderr=err)
                _, p.returncode, used = os.wait4(p.pid, 0)
                out.seek(0)
                err.seek(0)
                spent = re.search(r"(\d+) reductions", err.read())
                return re.findall(r"^\{(\w+),(\d+),(-?\d+)\}", out.read(), re.M), spent and int(spent[1]), used.ru_maxrss / (2**20 if sys.platform == "darwin" else 2**10)

        answers, reductions = {}, {}
        for name in machines:
            said, spent, _ = once(name)
            if len(said) != 13: sys.exit(f"{name} does not finish")
            if spent: reductions[name] = spent
            for program, _, answer in said:
                if answers.setdefault(program, answer) != answer: sys.exit(f"{program}: {name} answers {answer}, another {answers[program]}")
        # The prototype with C comes from an older source.
        if len({n for name, n in reductions.items() if name != "tier_c"}) != 1: sys.exit(f"different reductions: {reductions}")
        raw, memory, r = [], {name: [] for name in machines}, random.Random(1)
        for run in range(a.runs):
            for name in r.sample(list(machines), len(machines)):
                load = os.getloadavg()[0]
                said, _, most = once(name)
                memory[name].append(most)
                for program, us, _ in said: raw.append((run + 1, name, program, int(us), load))
        median = lambda program, name: statistics.median(us for _, n, p, us, _ in raw if n == name and p == program)
        loads = [l for *_, l in raw]
        lines = [f"# medians of {a.runs} interleaved runs, microseconds. Load average {min(loads):.1f} to {max(loads):.1f}, median {statistics.median(loads):.1f}. Reductions: {reductions}",
                 "\t".join(["program", *machines])]
        for program in answers: lines.append("\t".join([program, *(str(round(median(program, name))) for name in machines)]))
        for against in ("interpreter", "tier_c", "beam_interpreter", "beam_jit"):
            if against in machines: lines.append("\t".join([f"mean_vs_{against}", *(f"{statistics.geometric_mean([median(p, n) / median(p, against) for p in answers]):.3f}" for n in machines)]))
        lines.append("\t".join(["most_memory_MB", *(f"{statistics.median(memory[n]):.0f}" for n in machines)]))
        print("\n".join(lines).expandtabs(18))
        if a.out:
            with open(a.out, "w") as f: f.write(header + "\n".join(lines) + "\n\n# every run\nrun\tmachine\tprogram\tmicroseconds\tload\n" + "".join(f"{i}\t{n}\t{p}\t{us}\t{l:.1f}\n" for i, n, p, us, l in raw))
    finally: shutil.rmtree(work)


if __name__ == "__main__": main()
