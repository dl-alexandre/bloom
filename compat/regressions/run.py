#!/usr/bin/env python3
"""Runs regressions.erl, calls whose answers once differed from OTP's, on the OTP on PATH and on this project's VM and compares what they print.
Then does the same with booted.erl, for what needs a whole system, on an installation of OTP that scripts/otp.sh has made.

    python3 compat/regressions/run.py             builds the VM first
    VM=path python3 compat/regressions/run.py     with a VM that is already built

    HEAP=0 python3 compat/regressions/run.py      with a collection at every chance
    BUDGET=7 python3 compat/regressions/run.py    with turns of 7 reductions

With OTHER_OTP=/path/to/bin of another release it does the same with that one.
For first_port's driver list, SCTP_OTP names the space-separated major releases built with SCTP.
Exits 1 if a line differs.
"""
import collections, concurrent.futures, itertools, os, re, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..", "..")
ENV = {**os.environ, "ERL_CRASH_DUMP": "/dev/null"}
ABOUT = 'io:format("~s ~s ~s", [code:lib_dir(), erlang:system_info(otp_release), erlang:system_info(version)]), halt().'


# What goes differently in booted.erl by choice: what OTP says, and what is said here.
CHOSEN = {
    "too_long_for_its_head": ("status 0: [ok,ok,0] | [ok,ok,0]", "status 0: [{error,einval},ok,4] | [{error,einval},ok,4]"),
    "put_nothing_back": ("status 0: [ok,ok,{error,emsgsize}]", "status 0: [ok,ok,{ok,<<\"abc\">>}]"),
}


def compare(vm, bin, work):
    """What there is to say about one release, and how many lines differ."""
    tool = lambda name: os.path.join(bin, name) if bin else name
    out = tempfile.mkdtemp(dir=work)
    # Without the types of the compiler, which a VM may miss but must not demand.
    subprocess.run([tool("erlc"), "-W0", "+strip_types", "-o", out, os.path.join(HERE, "regressions.erl")], env=ENV, check=True)
    library, release, version = subprocess.run([tool("erl"), "-noshell", "-eval", ABOUT], env=ENV, stdout=subprocess.PIPE, check=True).stdout.decode().splitlines()[-1].rsplit(" ", 2)
    paths = [a for app in sorted(os.listdir(library)) if app.split("-")[0] in ("erts", "stdlib", "kernel") for a in ("-pa", os.path.join(library, app, "ebin"))]
    flags = [x for name in ("HEAP", "BUDGET") if name in os.environ for x in (f"--{name.lower()}", os.environ[name])]
    otp = subprocess.Popen([tool("erl"), "-noshell", "-pa", out, "-eval", "regressions:start(), halt()."], env=ENV, stdout=subprocess.PIPE)
    own = subprocess.run([vm, "-pa", out, *paths, "--otp", release, version, *flags, "regressions", "start"], env=ENV, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
    otp = otp.communicate()[0].decode("latin1").replace("\r", "").rstrip("\n").split("\n")
    own = own.stdout.decode("latin1").rstrip("\n").split("\n")
    said = []
    if own[-1] == "result ok": own.pop()
    else: said.append(f"the VM did not finish: {own[-1][:300]}")
    # Every part has to have been there, or this would pass without having compared anything.
    parts = collections.Counter(re.match(r"\{(\w+)", l)[1] for l in otp if l.startswith("{"))
    if len(parts) != 15: said.append(f"OTP did not finish: {otp[-1][:300]}")
    wrong = collections.defaultdict(list)
    for a, b in itertools.zip_longest(otp, own, fillvalue="nothing"):
        if a != b: wrong[re.sub(r"^\{(\w+).*", r"\1", a)].append((a, b))
    for part, pairs in wrong.items():
        said.append(f"{part}: {len(pairs)} of {parts[part]} differ")
        for a, b in pairs[:3]: said += [f"  OTP  {a[:300]}", f"  here {b[:300]}"]
    count = sum(map(len, wrong.values()))
    said.append(f"OTP {release}: {len(otp)} calls, {count} differ")
    bad = len(said) > 1
    systems, different = booted(vm, tool, library, release, work)
    said += different + [f"OTP {release}: {systems} systems, {len(different)} went differently"]
    return said, bad or different


def invalid_thresholds(erl, vm, own, out):
    """Compare the first diagnostic byte for byte, including its line ending, and the exit status."""
    def result(command):
        done = subprocess.run(command, cwd=out, env=ENV, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=30)
        return done.returncode, done.stderr.partition(b"\n")[0]

    differences = []
    for flag in ("+sbwt", "+sbwtdcpu", "+sbwtdio", "+swt"):
        for args in ([flag, "bad"], [flag + "bad"]):
            end = ["-noshell", "-eval", "halt()."]
            expected = result([erl, *args, *end])
            for mode, command in (("direct", [vm, *args, "booted"]), ("boot", [own, *args, *end])):
                actual = result(command)
                if actual != expected or expected[0] != 1:
                    differences.append(f"{mode} {args}: OTP {expected}, here {actual}")
    return differences


def booted(vm, tool, library, release, work):
    """How many systems have been started with booted.erl, and what there is to say about those that went differently."""
    own = os.path.join(work, f"otp{release}")
    options = ["--with-sctp"] if release in os.environ.get("SCTP_OTP", "").split() else []
    subprocess.run([os.path.join(ROOT, "scripts", "otp.sh"), os.path.dirname(library), vm, own, *options], check=True)
    out = tempfile.mkdtemp(dir=work)
    subprocess.run([tool("erlc"), "-o", out, os.path.join(HERE, "booted.erl")], env=ENV, check=True)
    with open(os.path.join(HERE, "booted.erl")) as f: names = re.findall(r"(\w+)/0", re.search(r"-export\(\[(.*)\]\)", f.read())[1])

    def run(side, name):
        erl = tool("erl") if side == "OTP" else os.path.join(own, "bin", "erl")
        try: done = subprocess.run([erl, "-noshell", "-pa", out, "-s", "booted", name, "-s", "init", "stop"], cwd=out, env=ENV, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.STDOUT, timeout=60)
        except subprocess.TimeoutExpired: return "has not ended"
        # The words of the last message, for who ends the system says it, are those of each.
        lines = [l for l in done.stdout.decode("latin1").replace("\r", "").split("\n") if l and "terminated" not in l and "Crash dump" not in l and "first process has ended" not in l]
        return f"status {done.returncode}: " + " | ".join(lines)

    with concurrent.futures.ThreadPoolExecutor(4) as pool:
        otp, here = [list(pool.map(lambda n: run(side, n), names)) for side in ("OTP", "here")]
    flags = invalid_thresholds(tool("erl"), vm, os.path.join(own, "bin", "erl"), out)
    return len(names) + 16, flags + [f"{n}:\n  OTP  {a[:300]}\n  here {b[:300]}" for n, a, b in zip(names, otp, here) if (a, b) != CHOSEN.get(n, (a, a))]


def main():
    with tempfile.TemporaryDirectory(prefix="regressions-") as work:
        vm = os.environ.get("VM")
        if not vm:
            vm = os.path.join(work, "vm")
            built = subprocess.run([os.path.join(ROOT, "scripts", "blood"), "--db", os.path.join(work, "db"), "build", "vm.cli.main", "-o", vm], cwd=ROOT, stdout=subprocess.PIPE, stderr=subprocess.STDOUT)
            if built.returncode: sys.exit(built.stdout.decode())
        with concurrent.futures.ThreadPoolExecutor(2) as pool:
            done = list(pool.map(lambda bin: compare(vm, bin, work), [""] + [b for b in [os.environ.get("OTHER_OTP")] if b]))
        for said, _ in done: print("\n".join(said))
        sys.exit(any(bad for _, bad in done))


if __name__ == "__main__": main()
