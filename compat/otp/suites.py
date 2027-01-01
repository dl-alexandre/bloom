#!/usr/bin/env python3
"""Runs OTP's own test suites for `kernel`, once on OTP and once on this project's VM, and compares the lists of results, test by test.

    compat/otp/suites.py                        the suites of gen_tcp, gen_udp and inet, about 25 minutes. Exits 1 if a test has another result
    compat/otp/suites.py SUITE...               only these
    compat/otp/suites.py SUITE TEST...          only some tests of one suite
    VM=path LIMIT=1800 WORK=directory           the seconds a suite may take, and where everything goes that is made

It needs the sources of the OTP on PATH, which bench/vm/build_emu.sh puts into .cache/otp-emu, or OTP_SOURCE=directory. The suites are not
changed. Some ask for names of other computers: here all of those are this one. Tests that start a second node cannot do so without `epmd`,
neither here nor there, and count as skipped or failed on both sides.
"""
import glob, os, re, shlex, shutil, subprocess, sys, tempfile

HERE = os.path.dirname(os.path.abspath(__file__))
ROOT = os.path.join(HERE, "..", "..")
SUITES = ["gen_tcp_api_SUITE", "gen_tcp_echo_SUITE", "gen_udp_SUITE", "inet_SUITE", "inet_sockopt_SUITE", "gen_tcp_misc_SUITE"]
LIMIT = int(os.environ.get("LIMIT", 1800))
# OTP's hook of this name builds the helpers of the suites with `make` first.
STUB = "-module(ts_install_cth).\n-export([init/2, id/1]).\nid(_) -> ?MODULE.\ninit(_, _) -> {ok, none}.\n"
CONFIG = """{test_hosts, [localhost, broadcasthost]}.
{test_host_ipv4_only, {"localhost", "localhost", "127.0.0.1", {127,0,0,1}, "::ffff:127.0.0.1", {0,0,0,0,0,65535,32512,1}}}.
{test_host_ipv6_only, {"localhost", "localhost", "::1", {0,0,0,0,0,0,0,1}}}.
"""


def otp_installation():
    # Startup diagnostics can precede the response on stdout.
    output = subprocess.check_output([
        "erl", "-noshell", "-eval",
        'io:format("~notp-installation: ~s ~s ~s~n", [code:root_dir(), '
        'erlang:system_info(otp_release), erlang:system_info(version)]), halt().'
    ], text=True)
    (installation,) = [line for line in output.splitlines() if line.startswith("otp-installation: ")]
    return installation[len("otp-installation: "):].rsplit(" ", 2)


def launchers(root, version, programs, carrier):
    common = dict(os.environ, ROOTDIR=root, EMU="beam", ERL_CRASH_DUMP="/dev/null")
    stock = dict(common, BINDIR=f"{root}/erts-{version}/bin", PROGNAME="erl")
    # peer starts a fresh executable. The system erl script would reset
    # BINDIR to stock OTP, and arguments on the parent do not follow it.
    flags = f"-pa {shlex.quote(carrier)} -proto_dist bloom"
    bloom = dict(common, BINDIR=programs, PROGNAME=os.path.join(programs, "erlexec"),
                 ERL_AFLAGS=flags + " " + common.get("ERL_AFLAGS", ""))
    return (("otp", stock), ("here", bloom))


def main():
    names = sys.argv[1:]
    suites = [n for n in names if n.endswith("_SUITE")] or SUITES
    tests = [n for n in names if not n.endswith("_SUITE")]
    if tests and len(suites) != 1: sys.exit("tests of which suite?")
    root, release, version = otp_installation()
    source = os.environ.get("OTP_SOURCE") or next(iter(glob.glob(os.path.join(ROOT, ".cache", "otp-emu", f"otp_src_{release}.*"))), None)
    if not source: sys.exit(f"the sources of OTP {release} are not there")
    kernel = os.path.join(source, "lib", "kernel")
    work = os.path.abspath(os.environ.get("WORK") or tempfile.mkdtemp(prefix="otp-suites-"))
    os.makedirs(work, exist_ok=True)
    vm = os.environ.get("VM") or os.path.join(work, "vm")
    if "VM" not in os.environ and subprocess.run([os.path.join(ROOT, "scripts", "blood"), "build", "vm.cli.main", "-o", vm], cwd=ROOT).returncode: sys.exit("the VM cannot be built")
    programs, built = os.path.join(work, "bin"), os.path.join(work, "suites")
    for d in (programs, built): shutil.rmtree(d, ignore_errors=True), os.mkdir(d)
    for p in glob.glob(f"{root}/erts-{version}/bin/*"): os.symlink(os.path.abspath(vm) if os.path.basename(p) == "beam.smp" else p, os.path.join(programs, os.path.basename(p)))
    carrier = os.path.join(programs, "carrier")
    os.mkdir(carrier)
    subprocess.run(["erlc", "+deterministic", "-o", carrier, os.path.join(ROOT, "vm", "dist", "bloom_dist.erl")], check=True)

    with open(os.path.join(built, "ts_install_cth.erl"), "w") as f: f.write(STUB)
    with open(os.path.join(built, "local.config"), "w") as f: f.write(CONFIG)
    helpers = [f for p in ("kernel_test_*.erl", "socket_test_*.erl") for f in glob.glob(os.path.join(kernel, "test", p))]
    files = [os.path.join(kernel, "test", s + ".erl") for s in suites] + helpers + [os.path.join(HERE, "hear.erl"), os.path.join(built, "ts_install_cth.erl")]
    subprocess.run(["erlc", "-W0", "-I", os.path.join(kernel, "test"), "-I", os.path.join(kernel, "src"), "-o", built, *files], check=True)
    for s in suites:
        data = os.path.join(kernel, "test", s + "_data")
        if os.path.isdir(data): shutil.copytree(data, os.path.join(built, s + "_data"))
    helper = os.path.join(built, "inet_sockopt_SUITE_data", "sockopt_helper")
    if os.path.exists(helper + ".c"): subprocess.run(["cc", "-w", "-o", helper, helper + ".c"], check=True)

    wrong = 0
    for s in suites:
        running = []
        for side, environment in launchers(root, version, programs, carrier):
            at = os.path.join(work, f"{s}-{side}")
            shutil.rmtree(at, ignore_errors=True), os.mkdir(at)
            command = [os.path.join(environment["BINDIR"], "erlexec"), "-noshell", "-pa", built, "-run", "hear", "go", built, os.path.join(at, "logs"), s, *tests]
            environment["RESULTS"] = os.path.join(at, "results")
            running.append((at, subprocess.Popen(command, cwd=at, env=environment, stdin=subprocess.DEVNULL, stdout=open(os.path.join(at, "output"), "w"), stderr=subprocess.STDOUT)))
        results = []
        for at, job in running:
            try: job.wait(LIMIT)
            except subprocess.TimeoutExpired: job.kill(), print(f"{at}: no end after {LIMIT} s")
            lines = open(os.path.join(at, "results")).read().splitlines() if os.path.exists(os.path.join(at, "results")) else []
            # Some tests run several times, in one group after another. One that fails may have been called ok first: a hook is not told all.
            found, times, before = {}, {}, None
            for l in lines:
                if not (m := re.match(r"\w+:(?:\{(\w+),\S*\}|(\w+)) (ok|failed|skipped)( |$)", l)): continue
                test, result = m[1] or m[2], m[3]
                if before != (test, "ok") or result == "ok": times[test] = times.get(test, 0) + 1
                found[test if times[test] == 1 else f"{test}, time {times[test]}"] = (result, l)
                before = (test, result)
            results.append(found)
        there, here = results
        differs = [t for t in {**there, **here} if there.get(t, ("not run",))[0] != here.get(t, ("not run",))[0]]
        for t in differs: print(f"{s}:{t}\n   OTP:  {there.get(t, (0, 'not run'))[1][:600]}\n   here: {here.get(t, (0, 'not run'))[1][:600]}")
        how = ", ".join(f"{sum(r == x for r, _ in there.values())} {x}" for x in ("ok", "failed", "skipped"))
        print(f"{s}: {len(there)} tests on OTP {release}, erts {version} ({how}), {len(differs)} with another result here", flush=True)
        wrong += len(differs) + (not there)
    if "WORK" not in os.environ: shutil.rmtree(work)
    sys.exit(1 if wrong else 0)


if __name__ == "__main__": main()
