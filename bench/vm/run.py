#!/usr/bin/env python3
"""Times sequential.erl, concurrent.erl or libraries.erl on this project's VM, on the BEAM with and without its JIT, and on AtomVM's interpreter.

    bench/vm/run.py sequential            prints a table, about a minute and a half
    bench/vm/run.py concurrent            the same for processes and messages, and the memory of a waiting process
    bench/vm/run.py libraries             for tables, regular expressions and compression, with a mean for each
    GROUP=ets bench/vm/run.py libraries   only the tables
    bench/vm/run.py sequential --update   also writes results-sequential.tsv
    VM=path bench/vm/run.py concurrent    with a VM that is already built

The same .beam file runs on all of them. It is compiled by the OTP on PATH, which must be the release that
build_emu.sh builds without a JIT. A column whose VM is not built is left out: compat/atomvm/setup.sh makes AtomVM,
bench/vm/build_emu.sh the other one.

For concurrent.erl the BEAM runs twice: as it comes, with a scheduler per core, and with one scheduler (`_one`), which is what
this VM has so far. Neither is always the faster one, so each program is compared with the faster of the two. With one scheduler
it gets `+IOs false`. Without that it asks macOS for events before every turn of a process, and takes three to four times as long. AtomVM gets 20 seconds for concurrent.erl, once: it is made for a few
processes in little memory.

A run counts only if all other programs of the computer together used less than two of its cores meanwhile. Otherwise it is
made again, for at most PATIENCE seconds (600) in all. After that it counts, and the last line says how many did.
"""
import ctypes, os, re, resource, shutil, statistics, subprocess, sys, tempfile, time

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.abspath(os.path.join(HERE, "..", ".."))
sys.path.insert(0, os.path.join(ROOT, "scripts"))
from gate import gate
EMU = os.path.join(ROOT, ".cache", "otp-emu", "otp_src_28.5", "bin", "erl")
ATOMVM = os.path.join(ROOT, ".cache", "atomvm", "build")
ONE = ["+S", "1:1", "+IOs", "false"]
ENV = {**os.environ, "ERL_CRASH_DUMP": "/dev/null"}


def peak(command, work):
    """The most memory a command ever had, in bytes."""
    if sys.platform.startswith("linux"):
        # wait4 reports this child's high-water RSS in KiB on Linux.
        with subprocess.Popen(command, cwd=work, stdout=subprocess.DEVNULL, stderr=subprocess.DEVNULL, env=ENV) as child:
            _, status, usage = os.wait4(child.pid, 0)
            child.returncode = os.waitstatus_to_exitcode(status)
            if child.returncode:
                raise subprocess.CalledProcessError(child.returncode, command)
            return usage.ru_maxrss * 1024
    said = subprocess.run(["/usr/bin/time", "-l", *command], cwd=work, stdout=subprocess.PIPE, stderr=subprocess.PIPE, env=ENV).stderr.decode()
    return int(re.search(r"(\d+)\s+maximum resident set size", said)[1])


def busy():
    """Seconds in which a core was not idle, of all cores together, and those of them that programs started here used."""
    if sys.platform != "darwin": return 0, 0
    system, load, size = ctypes.CDLL("/usr/lib/libSystem.dylib"), (ctypes.c_uint * 4)(), ctypes.c_uint(4)
    system.host_statistics(system.mach_host_self(), 3, ctypes.byref(load), ctypes.byref(size))
    used = resource.getrusage(resource.RUSAGE_CHILDREN)
    return (load[0] + load[1] + load[3]) / 100, used.ru_utime + used.ru_stime


def undisturbed(run, until):
    """What `run` answers when the other programs left the computer alone, and whether they did before `until`."""
    def watched(run):
        (all_before, own_before), start = busy(), time.time()
        said = run()
        (all_after, own_after), end = busy(), time.time()
        return said, all_after - all_before - (own_after - own_before) < 2 * (end - start)
    while True:
        while time.time() < until and not watched(lambda: time.sleep(0.5))[1]: pass
        said, alone = watched(run)
        if alone or time.time() > until: return said, alone


def main():
    header = gate()
    suite = next((a for a in sys.argv[1:] if a in ("sequential", "concurrent", "libraries")), None)
    if not suite: sys.exit(__doc__)
    concurrent = suite == "concurrent"
    work = tempfile.mkdtemp(prefix="bench-vm-")
    try:
        vm = os.environ.get("VM") or os.path.join(work, "vm")
        if vm.startswith(work):
            built = subprocess.run([os.path.join(ROOT, "scripts", "blood"), "build", "vm.cli.main", "--opt", "3", "--lto", "full", "-o", vm], cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            if built.returncode: sys.exit(built.stdout.decode())
        subprocess.run(["erlc", "-o", work, os.path.join(HERE, suite + ".erl")], check=True)
        erl = [*(["+P", "1000000"] if concurrent else []), "-noshell", "-s", suite, "start", "-s", "init", "stop"]
        otp = subprocess.run(["erl", "-noshell", "-eval", "io:put_chars(code:lib_dir()), halt()."], check=True, stdout=subprocess.PIPE, env=ENV).stdout.decode()
        library = [x for d in sorted(os.listdir(otp)) if d.startswith(("erts-", "kernel-", "stdlib-")) for x in ("-pa", os.path.join(otp, d, "ebin"))]
        here = [vm, *library, "-pa", work, suite]
        if suite == "libraries":
            # With all of OTP running, because `crypto` needs it. The VM is started as `erl` would.
            root, release, version = subprocess.run(["erl", "-noshell", "-eval", 'io:format("~s ~s ~s", [code:root_dir(), erlang:system_info(otp_release), erlang:system_info(version)]), halt().'], check=True, stdout=subprocess.PIPE, env=ENV).stdout.decode().rsplit(" ", 2)
            here = [vm, "--", "-root", root, "-bindir", f"{root}/erts-{version}/bin", "-progname", "erl", "--", "-home", os.path.expanduser("~"), "--", *erl]
            ENV.update(ROOTDIR=root, BINDIR=f"{root}/erts-{version}/bin", EMU="beam", PROGNAME="erl", NATIVE=os.path.join(work, "library"))
            tests = os.path.join(ROOT, "compat", "otp")
            how = ["-bundle", "-undefined", "dynamic_lookup"] if sys.platform == "darwin" else ["-shared", "-fPIC"]
            subprocess.run(["cc", "-O2", *how, f"-I{root}/usr/include", "-o", ENV["NATIVE"] + ".so", os.path.join(tests, "native.c")], check=True)
            subprocess.run(["erlc", "+nowarn_deprecated_function", "-o", work, *(os.path.join(tests, m + ".erl") for m in ("native", "steps", "calls"))], check=True, stdout=subprocess.DEVNULL)
            # `crypto` is not built with the BEAM without JIT. That of the installation fits, for it is the same release.
            crypto = next(os.path.join(otp, d, "ebin") for d in os.listdir(otp) if d.startswith("crypto-"))
        machines = {"here": (here, 5), "beam_jit": (["erl", *erl], 5)}
        if concurrent: machines["beam_jit_one"] = (["erl", *ONE, *erl], 5)
        if os.path.exists(EMU):
            machines["beam_interpreter"] = (["env", "-u", "ROOTDIR", "-u", "BINDIR", EMU, *(["-pa", crypto] if suite == "libraries" else []), *erl], 5)
            if concurrent: machines["beam_interpreter_one"] = ([EMU, *ONE, *erl], 5)
        if suite != "libraries" and os.path.exists(os.path.join(ATOMVM, "src", "AtomVM")):
            machines["atomvm_interpreter"] = ([os.path.join(ATOMVM, "src", "AtomVM"), os.path.join(work, suite + ".beam"), os.path.join(ATOMVM, "libs", "atomvmlib.avm")], 1 if concurrent else 2)
        if "ONLY" in os.environ: machines = {m: c for m, c in machines.items() if m in os.environ["ONLY"].split(",")}
        times, answers, disturbed = {}, {}, 0
        until = time.time() + int(os.environ.get("PATIENCE", 600))
        for i in range(int(os.environ.get("RUNS", 5))):
            for machine, (command, runs) in machines.items():
                if i >= runs: continue
                def run():
                    try: return subprocess.run(command, cwd=work, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL, env=ENV, timeout=20 if machine.startswith("atomvm") and concurrent else 60).stdout.decode()
                    except subprocess.TimeoutExpired as e: return (e.stdout or b"").decode()
                said, alone = undisturbed(run, until)
                disturbed += not alone
                for name, us, answer in re.findall(r"^\{(\w+),(\d+),(-?\d+)\}", said, re.M):
                    times.setdefault(name, {}).setdefault(machine, []).append(int(us))
                    if answers.setdefault(name, answer) != answer: sys.exit(f"{name}: {machine} answers {answer}, another {answers[name]}")
        lines = ["\t".join(["program", *machines])]
        for name, by in times.items(): lines.append("\t".join([name, *(str(round(statistics.median(by[m]))) if m in by else "-" for m in machines)]))
        if concurrent:
            bytes_each = []
            for machine, (command, _) in machines.items():
                if machine == "atomvm_interpreter": bytes_each.append("-"); continue
                with_function = lambda f: [f if c == "start" else c for c in command] if machine != "here" else [*command, f]
                idle, none = (statistics.median(peak(with_function(f), work) for _ in range(3)) for f in ("idle", "none"))
                bytes_each.append(str(round((idle - none) / 100000)))
            lines.append("\t".join(["bytes_of_one_waiting", *bytes_each]))
        print("\n".join(lines).expandtabs(22))
        fastest = lambda by, m: min(statistics.median(by[x]) for x in (m, m + "_one") if x in by)
        for m in list(machines)[1:]:
            if m.endswith("_one"): continue
            ratios = {name: statistics.median(by["here"]) / fastest(by, m) for name, by in times.items() if "here" in by and m in by}
            if not ratios: continue
            groups = {"": ratios}
            if suite == "libraries":
                groups = {}
                for name, r in ratios.items(): groups.setdefault(name.split("_")[0] + ": ", {})[name] = r
            for group, of in groups.items():
                low, high = min(of, key=of.get), max(of, key=of.get)
                print(f"{group}time here / {m}: {of[low]:.2f} ({low}) to {of[high]:.2f} ({high}), geometric mean {statistics.geometric_mean(of.values()):.2f}, {len(of)} programs")
        spread = max(max(t) / min(t) for by in times.values() for t in by.values())
        print(f"microseconds, medians of 5 runs, for AtomVM of {1 if concurrent else 2}; slowest over fastest run of one program: {spread:.2f} at most; disturbed runs among them: {disturbed}")
        if "--update" in sys.argv:
            with open(os.path.join(HERE, f"results-{suite}.tsv"), "w") as f: f.write(header + "\n".join(lines) + "\n")
    finally: shutil.rmtree(work)


if __name__ == "__main__": main()
