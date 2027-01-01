#!/usr/bin/env python3
"""What machine code costs: the time to load a module, the size of the code, and the time and memory it takes to start OTP.

    VM=path bench/vm/jit_cost.py [--runs 9] [--out cost.tsv]

The same Erlang program asks every machine to prepare the same files with erlang:prepare_loading/2, which reads and compiles a module but
does not put it in place. The difference between this VM with and without its compiler is what compiling takes. How large the code of the
BEAM is comes from the listing that `+JDdump true` writes: four bytes for each instruction, and the data between them.
"""
import argparse, glob, os, platform, re, shutil, statistics, subprocess, sys, tempfile, time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "scripts"))
from gate import gate
EMU = os.environ.get("EMU_ERL") or os.path.join(ROOT, ".cache", "otp-emu", "otp_src_28.5", "bin", "erl")
MODULES = ["sequential", "queue", "maps", "gen_server", "proplists", "lists", "erl_lint", "beam_ssa_opt"]
PREPARE = """-module(prepare_cost).
-export([main/0]).
main() ->
    Files = init:get_plain_arguments(),
    All = [begin {ok, B} = file:read_file(F), {list_to_atom(filename:basename(F, ".beam")), B} end || F <- Files],
    [begin [once(M, B) || _ <- lists:seq(1, 3)], Us = lists:sort([once(M, B) || _ <- lists:seq(1, 15)]), io:format("~s ~p~n", [M, lists:nth(8, Us)]) end || {M, B} <- All],
    halt().
once(M, B) ->
    erlang:garbage_collect(),
    T = erlang:monotonic_time(nanosecond),
    P = erlang:prepare_loading(M, B),
    Ns = erlang:monotonic_time(nanosecond) - T,
    false = is_tuple(P),
    Ns div 1000.
"""


def functions(path):
    said = subprocess.run(["erl", "-noshell", "-eval", f'{{beam_file, _, _, _, _, F}} = beam_disasm:file("{path}"), io:format("~p ~p", [length(F), lists:sum([length(I) || {{function, _, _, _, I}} <- F])]), halt().'], check=True, stdout=subprocess.PIPE).stdout
    return list(map(int, said.split()))


def listed(path):
    """The bytes of a listing of the BEAM's JIT, for a processor whose instructions all have four."""
    size = 0
    for line in open(path):
        line = line.strip()
        if line.startswith(".byte"): size += line.count(",") + 1
        elif line.startswith((".word", ".xword")): size += (8 if line.startswith(".xword") else 4) * (line.count(",") + 1)
        elif line and not line.startswith((".", "#")) and not line.endswith(":"): size += 4
    return size


def main():
    header = gate(mixed=True)
    a = argparse.ArgumentParser()
    a.add_argument("--runs", type=int, default=9)
    a.add_argument("--out")
    a = a.parse_args()
    vm = os.path.abspath(os.environ["VM"])
    work = tempfile.mkdtemp(prefix="jit-cost-")
    try:
        subprocess.run(["erlc", "-o", work, os.path.join(HERE, "sequential.erl")], check=True)
        with open(os.path.join(work, "prepare_cost.erl"), "w") as f: f.write(PREPARE)
        subprocess.run(["erlc", "-o", work, os.path.join(work, "prepare_cost.erl")], check=True)
        about = subprocess.run(["erl", "-noshell", "-eval", 'io:format("~s ~s", [code:root_dir(), erlang:system_info(version)]), halt().'], check=True, stdout=subprocess.PIPE).stdout.decode()
        root, version = about.rsplit(" ", 1)
        programs = os.path.join(work, "bin")
        os.mkdir(programs)
        for p in glob.glob(f"{root}/erts-{version}/bin/*"):
            if not os.path.basename(p).startswith("beam."): os.symlink(p, os.path.join(programs, os.path.basename(p)))
        with open(os.path.join(programs, "beam.smp"), "w") as f: f.write(f'#!/bin/sh\nexec "{vm}" "$@"\n')
        os.chmod(os.path.join(programs, "beam.smp"), 0o755)
        env = {**{k: v for k, v in os.environ.items() if not k.startswith(("BLEAM_", "BLOOM_"))}, "ERL_CRASH_DUMP": "/dev/null"}
        here = ([os.path.join(programs, "erlexec")], {"ROOTDIR": root, "BINDIR": programs, "EMU": "beam", "PROGNAME": "erl"})
        machines = {"jit": (here[0], {**here[1], "BLEAM_JIT": "on"}), "interpreter": here, "beam_jit": (["erl"], {})}
        if os.path.exists(EMU): machines["beam_interpreter"] = (["env", "-u", "ROOTDIR", "-u", "BINDIR", EMU], {})

        def start(name, arguments):
            command, more = machines[name]
            with open(os.path.join(work, "said"), "w+") as out:
                began = time.monotonic()
                p = subprocess.Popen([*command, "-noshell", *arguments], cwd=work, env={**env, **more}, stdout=out, stderr=subprocess.DEVNULL)
                _, status, used = os.wait4(p.pid, 0)
                took = time.monotonic() - began
                p.returncode = status
                out.seek(0)
                said = out.read()
            if status: sys.exit(f"{name} fails: {said}")
            return said, took * 1000, (used.ru_utime + used.ru_stime) * 1000, used.ru_maxrss * (1 if sys.platform == "darwin" else 1024)

        files = [subprocess.run(["erl", "-noshell", "-eval", f'io:put_chars(code:which({m})), halt().'], cwd=work, check=True, stdout=subprocess.PIPE).stdout.decode() for m in MODULES]
        files = [f if f.startswith("/") else os.path.join(work, f) for f in files]
        subprocess.run(["erl", "+JDdump", "true", "-noshell", "-eval", " ".join(f"{{module, _}} = code:ensure_loaded({m})," for m in MODULES) + " halt()."], cwd=work, check=True, env=env)
        times, boots = {}, {}
        for run in range(a.runs):
            for name in machines:
                if run < 5:
                    for line in start(name, ["-s", "prepare_cost", "main", "-extra", *files])[0].splitlines():
                        m, us = line.split()
                        times.setdefault((m, name), []).append(int(us))
                boots.setdefault(name, []).append((*start(name, ["-eval", "halt()."])[1:], os.getloadavg()[0]))
        lines = [f"# time to prepare a module in microseconds, medians of {min(a.runs, 5)} starts of the median of 15. Load average {min(b[3] for v in boots.values() for b in v):.1f} to {max(b[3] for v in boots.values() for b in v):.1f}",
                 "\t".join(["module", "functions", "instructions", "file_bytes", *machines, "compiling", "per_function", "code_bytes", "beam_jit_code_bytes"])]
        for m, f in zip(MODULES, files):
            n, i = functions(f)
            t = {name: statistics.median(times[m, name]) for name in machines}
            said = subprocess.run([vm, "--damage", "1", "0", f], env={**env, "BLEAM_JIT": "on", "BLEAM_JIT_STATS": "1"}, stdout=subprocess.PIPE, stderr=subprocess.PIPE).stderr.decode()
            size = int(re.search(r"(\d+) bytes of machine code", said)[1])
            lines.append("\t".join(map(str, [m, n, i, os.path.getsize(f), *(round(x) for x in t.values()), round(t["jit"] - t["interpreter"]), f"{(t['jit'] - t['interpreter']) / n:.1f}", size, listed(os.path.join(work, m + ".asm")) if platform.machine() in ("arm64", "aarch64") else "-"])))
        lines += ["", f"# starting OTP and ending it, medians of {a.runs}", "machine\telapsed_ms\tprocessor_ms\tmost_memory_MB"]
        for name, v in boots.items(): lines.append("\t".join([name, *(f"{statistics.median(b[k] for b in v):.0f}" for k in (0, 1)), f"{statistics.median(b[2] for b in v) / 2**20:.0f}"]))
        print("\n".join(lines).expandtabs(16))
        if a.out:
            with open(a.out, "w") as f: f.write(header + "\n".join(lines) + "\n\n# every start\nmachine\telapsed_ms\tprocessor_ms\tmemory_bytes\tload\n" + "".join(f"{n}\t{b[0]:.1f}\t{b[1]:.1f}\t{b[2]}\t{b[3]:.1f}\n" for n, v in boots.items() for b in v))
    finally: shutil.rmtree(work)


if __name__ == "__main__": main()
