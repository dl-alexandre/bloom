#!/usr/bin/env python3
"""Runs calls.erl, processes.erl, library.erl and the modules of random steps (tables, streams, disk and so on) on the OTP on PATH and on this project's VM and compares what they print, line by line.

    compat/otp/compare.py                 all parts
    compat/otp/compare.py two             only this one
    VM=path compat/otp/compare.py         with a VM that is already built

    HEAP=0 compat/otp/compare.py          with a collection at every chance
    FEWER=10 compat/otp/compare.py lists  with a tenth of the calls or steps
    BUDGET=7 compat/otp/compare.py cases  with turns of 7 reductions, so that processes take turns at other places

A line is one call: function, arguments, answer. For `cases` it is one question about processes, for `random` what a group
of processes did and what each of them saw, and for `binaries` what became of some binaries. Exits 1 if one differs, or if
the VM still has a long binary at the end that nobody can reach.

For the rest, OTP's own library modules and random steps, a line has a hash of all there is to compare. Both sides print the calls whose hashes
differ again, in full.

Programs about processes wait up to 100 ms for each other, which is too short for OTP now and then if the computer is busy.
So where the answers differ OTP is asked again, up to three times. The VM is not: it has to be right the first time.
With hashes OTP is asked again once. It names the wrong line in the trace of a failing built-in function, that of the next call, if
the process had no reductions left and had to wait before the function began: about one time in 40.
"""
import collections, concurrent.futures, glob, os, re, shutil, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..", "..")
LIBRARY = ["lists", "maps", "string", "binary", "trees", "small", "rand", "more"]
# Parts that are modules of their own, and print hashes, too.
STATEFUL = ["tables", "streams", "disk", "cells", "packets", "expressions", "mistakes", "ram", "traces", "native", "drivers", "programs", "frames"]
# Those need applications of OTP that have libraries, `crypto` and `asn1`, so they run in a system that has booted.
BOOTED = ["secrets", "encodings", "sockets", "bare_sockets"]
# Programs with libraries of their own, which say with `start` what they have seen.
RECORDS = {"down_order": ["normal", "signal", "kill", "exception"],
           "notices": ["long_name", "monitor_aside", "release_aside", "churn", "no_down", "retired", "of_false"]}
PROGRAMS = list(RECORDS)
# Those of them that load code while they run, so they run in a system that has booted, too.
BOOTED_PROGRAMS = ["notices"]
PARTS = ["one", "two", "three", "operators", "text", "terms", "specifications", "cases", "random", "binaries", *LIBRARY, *STATEFUL, *BOOTED, *PROGRAMS]
OF_PROCESSES = {"cases", "random", "binaries"}
# OTP reports there about processes that crash, too.
QUIET = ["-noshell", "-kernel", "logger_level", "none"]
ENV = {**os.environ, "ERL_CRASH_DUMP": "/dev/null", "NATIVE_VARIABLE": "a value"}
ENV.pop("STOCK", None)


def program_lines(part, own, status, lines):
    """Even identical partial runs must differ. Only the standalone VM prints result ok."""
    records = [line for line in lines if line.startswith("{")]
    complete = [line[1:].split(",", 1)[0] for line in records if line.endswith("}")]
    marker = not own or part in BOOTED_PROGRAMS or lines[-1:] == ["result ok"]
    if status or not marker or complete != RECORDS[part] or len(records) != len(complete):
        side = "VM" if own else "OTP"
        records.append(f"{side} did not finish {part} (status {status}, {len(complete)} records, marker {marker})")
    return records


def unequal(work, part, otp, own):
    """Pairs of lines that differ. `diff` finds them, so that a line too many does not make all after it differ."""
    names = []
    for side, lines in (("otp", otp), ("own", own)):
        names.append(os.path.join(work, f"{part}.{side}"))
        with open(names[-1], "w") as f: f.writelines(l + "\n" for l in lines)
    said = subprocess.run(["diff", *names], stdout=subprocess.PIPE).stdout.decode().split("\n")
    left, right = [], []
    for line in said + ["end"]:
        if line[:1] == "<": left.append(line[2:])
        elif line[:1] == ">": right.append(line[2:])
        elif line != "---":
            for i in range(max(len(left), len(right))): yield left[i] if i < len(left) else "nothing", right[i] if i < len(right) else "nothing"
            left, right = [], []


def only_later_lines(otp, own):
    """Whether two answers in full differ in nothing but their hashes and source lines that OTP names later than the VM.
    OTP ends what it displays with a carriage return."""
    a, b = (re.split(r"\{line,(\d+)\}", x.rstrip("\r").partition(",")[2]) for x in (otp, own))
    return len(a) == len(b) and a[::2] == b[::2] and all(int(x) >= int(y) for x, y in zip(a[1::2], b[1::2]))


def main():
    work = tempfile.mkdtemp(prefix="otp-compare-")
    try:
        vm = os.environ.get("VM") or os.path.join(work, "vm")
        if vm.startswith(work):
            built = subprocess.run([os.path.join(ROOT, "scripts", "blood"), "build", "vm.cli.main", "-o", vm], cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            if built.returncode: sys.exit(built.stdout.decode())
        about = subprocess.run(["erl", "-noshell", "-eval", """[{ok, _} = compile:file(F, [{outdir, "."}, report_errors]) || F <- filelib:wildcard("%s/*.erl")], ok = processes:prepare(),
            io:format("prepared ~s ~s ~s", [code:lib_dir(), erlang:system_info(otp_release), erlang:system_info(version)]), halt().""" % HERE],
            cwd=work, env=ENV, stdout=subprocess.PIPE).stdout.decode()
        if "prepared" not in about: sys.exit(about + "\nerl could not compile what is compared")
        about = about.split("prepared ")[1]
        library, release, version = about.rsplit(" ", 2)
        paths = [a for name in ("erts", "stdlib", "kernel") for p in glob.glob(f"{library}/{name}-*/ebin") for a in ("-pa", p)]

        # One library for both sides, made with OTP's own header.
        include = "-I" + os.path.join(library, "..", "usr", "include")
        def library_of(source, name, *more):
            how = ["-bundle", "-undefined", "dynamic_lookup"] if sys.platform == "darwin" else ["-shared", "-fPIC"]
            subprocess.run(["cc", "-O1", "-Wno-deprecated-declarations", *how, include, *more, "-o", os.path.join(work, name + ".so"), os.path.join(HERE, source)], check=True)
        ENV.update(NATIVE=os.path.join(work, "library"), DRIVERS=work)
        if "drivers" in (sys.argv[1:] or PARTS):
            library_of("driver.c", "driver")
            # One that is locked as a whole and never unloaded, and one that is not called what its file is.
            library_of("driver.c", "locked", "-DNAME=locked", "-DFLAGS=0")
            library_of("driver.c", "misnamed", "-DNAME=other")
        if {"native", "down_order"} & set(sys.argv[1:] or PARTS): library_of("native.c", "library")
        if "notices" in (sys.argv[1:] or PARTS):
            ENV["NOTICES"] = work
            library_of("notices.c", "notices")
            for name, *flags in [("churn_a", "-DCHURN"), ("churn_b", "-DCHURN"), ("churn_nodown", "-DCHURN", "-DNO_DOWN"), ("false", "-DOF_FALSE")]:
                library_of("notices.c", name, *flags)
        if {"native", "drivers"} & set(sys.argv[1:] or PARTS):
            # And what the header here says about memory has to be what that one says.
            said = []
            for header in ([include], ["-DOWN"]):
                subprocess.run(["cc", *header, "-o", os.path.join(work, "layout"), os.path.join(HERE, "layout.c")], check=True)
                said.append(subprocess.run([os.path.join(work, "layout")], stdout=subprocess.PIPE).stdout.decode())
            if said[0] != said[1]: sys.exit("the types of vm/nif/interface.h or vm/nif/driver.h do not lie in memory as those of OTP do: compare what compat/otp/layout.c prints for both")

        if "encodings" in (sys.argv[1:] or PARTS): subprocess.run(["erl", "-noshell", "-s", "encodings", "prepare", "-s", "init", "stop"], cwd=work, env=ENV, stdin=subprocess.DEVNULL, check=True)
        root = os.path.dirname(library)
        flags = [x for name in ("HEAP", "BUDGET") if name in os.environ for x in (f"--{name.lower()}", os.environ[name])]
        ENV.update(ROOTDIR=root, BINDIR=f"{root}/erts-{version}/bin", EMU="beam", PROGNAME="erl")

        def started(side, module, function):
            """The command that runs a function of a module in a system that has booted, or on the VM alone."""
            call = [*QUIET, "-pa", work, "-s", module, function, "-s", "init", "stop"]
            if side == "otp": return ["erl", *call]
            if module in BOOTED + BOOTED_PROGRAMS: return [vm, *flags, "--", "-root", root, "-bindir", ENV["BINDIR"], "-progname", "erl", "--", "-home", os.environ["HOME"], "--", *call]
            return [vm, "-pa", work, *paths, "--otp", release, version, *flags, *(["--stats"] if function == "binaries" else []), module, function]

        def place(side):
            """A directory of its own for this side, which files are written to."""
            return tempfile.mkdtemp(prefix=side, dir=work)

        def in_full(calls, module, sides=("otp", "own"), **more):
            """What these sides say in full about these calls."""
            chosen = {**ENV, "AGAIN": ",".join(calls), **more}
            for side in sides:
                yield subprocess.run(started(side, module, "again"), cwd=place("again"), env=chosen, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.DEVNULL).stdout.decode("utf8", "replace").split("\n")

        def said_by_otp(module, name, otp, own, first):
            """Whether OTP itself gives the VM's whole answer with another number of reductions left. A built-in function that
            gives up its turn and then fails is said to have failed on the line of the next call: `iolist_to_binary` does with
            100 of 4000 reductions or fewer left (`IOL2B_RESCHED_REDS` in `erl_iolist.c`)."""
            if not own.startswith("{" + first + ",") or not only_later_lines(otp, own): return False
            return any(next(in_full([name], module, ("otp",), BUMP=str(n)))[0].rstrip("\r") == own.rstrip("\r") for n in range(150, 4000, 350))

        def run(part, own):
            module = "processes" if part in OF_PROCESSES else "library" if part in LIBRARY else part if part in STATEFUL + BOOTED + PROGRAMS else "calls"
            # What the VM says there about processes that crash is not part of the answer, and what programs say there comes at any time.
            done = subprocess.run(started("own" if own else "otp", module, "start" if part in PROGRAMS else part), cwd=place("own" if own else "otp"), env=ENV if own or part not in BOOTED_PROGRAMS else {**ENV, "STOCK": "1"}, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE if own and part in OF_PROCESSES | set(STATEFUL + BOOTED + PROGRAMS) or part == "programs" else subprocess.STDOUT)
            lines = done.stdout.decode("utf8", "replace").replace("\r", "").rstrip("\n").split("\n")
            if part in PROGRAMS: return program_lines(part, own, done.returncode, lines)
            if own and part in BOOTED:
                if done.returncode: sys.stderr.write(f"the VM did not finish '{part}': status {done.returncode}\n")
            elif own and lines.pop() != "result ok": sys.stderr.write(f"the VM did not finish '{part}': status {done.returncode}\n" + "\n".join(lines[-2:]) + "\n")
            if own and part == "binaries" and b" 0 long binaries left" not in done.stderr: lines.append(done.stderr.decode().rstrip().split("\n")[-1])
            return lines

        parts = sys.argv[1:] or PARTS
        with concurrent.futures.ThreadPoolExecutor(4) as pool:
            jobs = [(p, pool.submit(run, p, False), pool.submit(run, p, True)) for p in parts]
        calls, again, different = 0, 0, collections.defaultdict(list)
        for part, otp, own in jobs:
            otp, own = otp.result(), own.result()
            calls += len(otp)
            wrong = list(unequal(work, part, otp, own))
            if os.getenv("HOT_MATRIX"):
                print(part, len(otp))
                if wrong: different[part].extend(wrong)
                continue
            for _ in range(3 if part in OF_PROCESSES else 0):
                if not wrong: break
                again += 1
                still = {here for _, here in unequal(work, part, run(part, False), own)}
                wrong = [(line, here) for line, here in wrong if here in still]
            if part in LIBRARY + STATEFUL + BOOTED:
                # In portions, for an environment variable has a limit.
                first = {line.rsplit(" ", 1)[0]: here.rsplit(" ", 1)[-1] for line, here in wrong if line.count(" ") == 2}
                # Sockets of one computer wait some milliseconds for each other in the cases of the first rounds, but never in the random steps. If
                # it is busy a few of those cases can go another way, so it counts what both say when they are asked alone. More than a few are wrong.
                waits = {n for n in first if part.endswith("sockets") and int(n.split(" ")[1]) < 10000}
                if len(waits) > 5: waits = set()
                names = list(first)
                wrong = [w for w in wrong if w[0].count(" ") != 2]
                # If there are very many, the first ones will do.
                for i in range(0, min(len(names), 1000), 500):
                    for w in zip(*in_full(names[i:i + 500], part if part in STATEFUL + BOOTED else "library"), names[i:i + 500]):
                        if w[0].startswith("{" + first[w[2]] + ",") or w[2] in waits and w[0] == w[1]: again += 1
                        else: wrong.append(w)
                wrong += [(name, name, name) for name in names[1000:]]
                for w in [w for w in wrong if len(w) == 3 and part in STATEFUL + BOOTED]:
                    if said_by_otp(part, w[2], w[0], w[1], first[w[2]]):
                        wrong.remove(w)
                        again += 1
            for line, here, *name in wrong: different[name[0].split(" ")[0] if name else re.match(r"\{(\{[^}]*\}|[^,]*)", line)[1] if line[:1] == "{" else "?"].append((line, here))
        for what, found in sorted(different.items(), key=lambda d: -len(d[1])):
            print(f"{what}: {len(found)}")
            for line, here in found[:int(os.environ.get("SHOW", 3))]:
                # Long answers from a little before the place where they begin to differ.
                start = max(0, len(os.path.commonprefix([line, here])) - 200) if max(len(line), len(here)) > 300 else 0
                print("   OTP ", line[:60] + " ... " if start else "", line[start:start + 300], "\n   here", line[:60] + " ... " if start else "", here[start:start + 300])
        wrong = sum(map(len, different.values()))
        print(f"{calls} calls, {wrong} answered differently than by OTP {release}, erts {version}" + (f", which was asked again {again} times" if again else ""))
        sys.exit(1 if wrong or not calls else 0)
    finally: shutil.rmtree(work)


if __name__ == "__main__": main()
