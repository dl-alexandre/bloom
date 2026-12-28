#!/usr/bin/env python3
"""Supplemental I1/I3/I6/I7/I10/I11 checks. VM=path ./port_identity.py [1 8 56]

Run compare.py and boot.py separately for strict OTP results. Tagged stderr below
is the raw order in this run. Never substitute it for either comparison.
"""
import os
from pathlib import Path
import re
import runpy
import subprocess
import sys
import tempfile

HERE = Path(__file__).resolve().parent


def tagged_driver():
    # Only the halt fixture gets tags. The three opens in boot.py are synchronous.
    source = (HERE / "driver.c").read_text()
    for old, new in [
        ("int is_second, is_quiet;", "int is_second, is_quiet, ordinal;"),
        ("p->is_quiet =", "static int opened; p->ordinal = ++opened; p->is_quiet ="),
        ('note(p->is_second ? "2" : "s")',
         'note(p->ordinal == 1 ? "A" : p->ordinal == 2 ? "B" : p->ordinal == 3 ? "C" : "?")'),
        ('note(sent > 0 ?', 'note(p->ordinal != 2 || driver_sizeq(p->port) != 250 ? "?" : sent > 0 ?'),
        ('note("w")', 'note(p->ordinal != 2 ? "?" : n == 250 ? "1" : n == 150 ? "2" : n == 50 ? "3" : "?")'),
    ]:
        if source.count(old) != 1:
            sys.exit(f"driver.c changed, review tag for {old}")
        source = source.replace(old, new)
    return source


def check_halt(r):
    # f requires the existing late send to return zero. 123 are pre-dequeue sizes.
    trace = r.stderr
    return (r.returncode == 1 and not r.stdout and trace.count(b"A") == trace.count(b"C") == 1
            and trace.translate(None, b"AC") == b"f123B")


def check_watch(r, n, engine="OTP"):
    footer = rb"result ok\n" if engine == "VM" else b""
    rows = re.fullmatch(rb"\{ordinary,(\d+),(\d+)\}\r?\n\{extra,(\d+),(\d+)\}\r?\n" + footer, r.stdout)
    return (r.returncode == 0 and r.stderr == b"xxsxxs" and rows
            and rows[1] == rows[3] == n.encode() and int(rows[2]) >= 4 and int(rows[4]) >= 5)


def main(work, vm, counts):
    env = dict(os.environ, DRIVER_SAYS="yes", LIBRARIES=str(work))
    query = 'io:format("~s ~s ~s", [code:root_dir(), erlang:system_info(otp_release), erlang:system_info(version)]), halt().'
    root, release, version = subprocess.check_output(
        ["erl", "+S", "1:1", "-noshell", "-eval", query], cwd=work, text=True, timeout=30).rsplit(" ", 2)
    root = Path(root)
    paths = [a for app in ("erts", "stdlib", "kernel") for p in (root / "lib").glob(app + "-*/ebin") for a in ("-pa", p)]
    subprocess.run(["erlc", "-o", work, HERE / "port_identity.erl"], cwd=work, check=True, timeout=30)
    how = ["-bundle", "-undefined", "dynamic_lookup"] if sys.platform == "darwin" else ["-shared", "-fPIC"]
    real = root / ("erts-" + version) / "bin"
    # Use boot.py's actual halt(1) expression and launch both emulators through erlexec.
    program = runpy.run_path(str(HERE / "boot.py"))["PROGRAMS"]["drivers"]
    own = work / "bin"
    own.mkdir()
    for p in real.iterdir():
        if not p.name.startswith("beam."):
            (own / p.name).symlink_to(p)
    (own / "beam.smp").symlink_to(vm)

    failed = False
    for case in ("watch", "halt"):
        source = HERE / "driver.c"
        if case == "halt":
            source = work / "tagged.c"
            source.write_text(tagged_driver())
        subprocess.run(["cc", "-O1", "-Wno-deprecated-declarations", *how, "-I", root / "usr/include",
                        source, "-o", work / "driver.so"], cwd=work, check=True, timeout=30)
        for n in counts:
            for engine, bindir in (("OTP", real), ("VM", own)):
                label = f"OTP {release}/{version} {engine} {n} {case}"
                if case == "watch":
                    cmd = (["erl", "+S", f"{n}:{n}", "-noshell", "-pa", work, "-s", "port_identity", "-s", "erlang", "halt"]
                           if engine == "OTP" else
                           [vm, "--schedulers", n, "-pa", work, *paths, "--otp", release, version, "--heap", "0", "port_identity"])
                    child = env
                else:
                    child = dict(env, ROOTDIR=str(root), BINDIR=str(bindir), EMU="beam", PROGNAME="erl")
                    cmd = [bindir / "erlexec", "+S", f"{n}:{n}", "-noshell", "-eval",
                           f"{n} = erlang:system_info(schedulers), " + program["eval"], *program["arguments"]]
                try:
                    r = subprocess.run(cmd, cwd=work, env=child, stdin=subprocess.DEVNULL, capture_output=True, timeout=30)
                except subprocess.TimeoutExpired as e:
                    sys.exit(f"{label} timed out stdout={e.stdout!r} stderr={e.stderr!r}")
                print(f"{label} status={r.returncode} stdout={r.stdout!r} stderr={r.stderr!r}", flush=True)
                if not (check_watch(r, n, engine) if case == "watch" else check_halt(r)):
                    print(f"{label} FAILED", flush=True)
                    failed = True
    return int(failed)


if __name__ == "__main__":
    counts = sys.argv[1:] or ["1"]
    if not all(re.fullmatch("[1-9][0-9]*", n) for n in counts):
        sys.exit("expected positive scheduler counts")
    with tempfile.TemporaryDirectory() as directory:
        sys.exit(main(Path(directory), Path(os.environ["VM"]).resolve(), counts))
