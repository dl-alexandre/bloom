#!/usr/bin/env python3
"""Force scheduler handoffs with a controllable test kernel and real host I/O."""
import argparse
import os
from pathlib import Path
import queue
import socket
import subprocess as sp
import tempfile
import threading
import time
from run import HERE, SRC, scan
from resilience import owns_listener, until


def registrations(port):
    with socket.create_connection(("127.0.0.1", port), timeout=1) as sock:
        sock.sendall(b"\x00\x01n")
        reply = sock.makefile("rb").read(4096)
        assert int.from_bytes(reply[:4], "big") == port
        return len(reply[4:].splitlines())


def sockets(proc):
    count = 0
    for p in Path(f"/proc/{proc.pid}/fd").iterdir():
        try:
            count += os.readlink(p).startswith("socket:")
        except FileNotFoundError:
            # A file operation may complete between readdir and readlink.
            continue
    return count


def check(opts, build, n):
    root = opts.otp
    erts = next(root.glob("erts-*/bin"))
    with tempfile.TemporaryDirectory(dir=build) as tmp:
        home = Path(tmp)
        with socket.socket() as sock:
            sock.bind(("127.0.0.1", 0))
            port = sock.getsockname()[1]
        env = dict(PATH=f"{root}/bin:/usr/bin:/bin", ERL_EPMD_PORT=str(port),
                   ERL_CRASH_DUMP="/dev/null", LANG="C.UTF-8", ROOTDIR=str(root),
                   EMU="beam", PROGNAME="erl", BINDIR=str(build), HOME=tmp,
                   TMPDIR=tmp, BLOOM_JIT=opts.jit, TSAN_OPTIONS="halt_on_error=1:exitcode=66")
        epmd = sp.Popen([root / "bin/epmd", "-address", "127.0.0.1", "-port", str(port)],
                        cwd=home, env=env, stdout=sp.DEVNULL, stderr=sp.DEVNULL)
        vm = None
        try:
            until(lambda: owns_listener(epmd, port), "epmd-bind")
            sched = [] if n == "default" else ["+S", f"{n}:{n}"]
            vm = sp.Popen([erts / "erlexec", *sched, "-noshell", "-noinput", "-pa", build,
                           "-bloom_public_cert", "public.der", "-s", "smp", "main"],
                          cwd=home, env=env, stdout=sp.PIPE, stderr=sp.STDOUT)
            events = queue.Queue()
            threading.Thread(target=scan, args=(vm.stdout, events), daemon=True).start()
            seen, opened, closed = [], set(), set()
            while True:
                event = events.get(timeout=35)
                if event is None:
                    break
                if event.startswith(("opened ", "closed ")):
                    what, handle = event.split()
                    if what == "opened":
                        assert handle not in opened
                        opened.add(handle)
                    else:
                        assert handle in opened and handle not in closed
                        closed.add(handle)
                    continue
                print(n, event, flush=True)
                if event == "baseline":
                    before = sockets(vm)
                elif event == "registered":
                    until(lambda: registrations(port) == 1, "registration")
                elif event == "retired":
                    until(lambda: registrations(port) == 0, "stale registration")
                    until(lambda: sockets(vm) == before, "socket leak")
                elif event.startswith("pass "):
                    seen.append(event.split()[1])
                elif event.startswith("schedulers "):
                    if n != "default":
                        assert int(event.split()[1]) == int(n)
                else:
                    raise RuntimeError(event)
                if event in ("baseline", "registered", "retired"):
                    (home / event).touch()
            if opts.audit:
                print(n, "opened", len(opened), "closed", len(closed), flush=True)
                assert len(opened) == 8 and closed == opened
            rc = vm.wait(timeout=3)
            print(n, "exit", rc, "passed", len(seen), flush=True)
            assert rc == 0 and seen == ["pending", "handoff", "unlink", "alias", "spawn", "kernel"]
        finally:
            for p in (vm, epmd):
                if p is not None:
                    if p.poll() is None:
                        p.kill()
                    p.wait()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for flag in ("otp", "vm"):
        parser.add_argument("--" + flag, type=lambda s: Path(s).resolve(), required=True)
    parser.add_argument("--schedulers", nargs="+", default=["1", "2", "8", "default"])
    parser.add_argument("--jit", choices=("off", "on"), default="off")
    parser.add_argument("--audit", action="store_true", help="require audit.py instrumentation")
    opts = parser.parse_args()
    with tempfile.TemporaryDirectory(dir=Path.cwd()) as tmp:
        build = Path(tmp)
        erts = next(opts.otp.glob("erts-*/bin"))
        for helper in ("erl_child_setup", "inet_gethost"):
            (build / helper).symlink_to(erts / helper)
        (build / "beam.smp").symlink_to(opts.vm)
        sp.run([opts.otp / "bin/erlc", "+deterministic", "-o", build, SRC / "bloom_dist.erl", HERE / "smp.erl"],
               check=True, timeout=45, env=dict(PATH="/usr/bin:/bin", HOME=tmp, TMPDIR=tmp,
               ERL_ROOTDIR=str(opts.otp), ERL_FLAGS="+S 2:2", ERL_CRASH_DUMP="/dev/null"))
        for n in opts.schedulers:
            check(opts, build, n)


if __name__ == "__main__":
    main()
