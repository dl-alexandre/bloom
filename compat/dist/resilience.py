#!/usr/bin/env python3
"""Serial Linux loopback fault tests. See RESILIENCE.md for resource gates."""
import argparse
import os
from pathlib import Path
import queue
import signal
import socket
import subprocess as sp
import tempfile
import threading
import time

from run import HERE, SLOW, SRC, scan

CASES = {
    "cycle": ["initial"] + ["cut", "rejoined", "relinked"] * 3,
    "restart": ["armed", "stopped", "restart", "fresh", "stale", "replaced"],
    "pending": ["freeze", "pending", "replace", "recovered"],
    "deferred": ["freeze", "resume", "abandoned", "reply", "relinked"],
    "inflight": ["freeze", "pending", "replace", "fresh"],
    "writers": ["duplex", "closed", "again"],
    "owners": ["owned", "lost"] * 2 + ["restored"],
}
LOOP = "127.0.0.1"


def require(condition, stage):
    if not condition:
        raise RuntimeError(stage)


def until(test, stage):
    for _ in range(200 * SLOW):
        if test():
            return
        time.sleep(.01)
    raise RuntimeError(stage)


def owns_listener(proc, port):
    # Never probe an existing service, even if another process won the bind.
    require(proc.poll() is None, "epmd-exit")
    fds = Path(f"/proc/{proc.pid}/fd")
    try:
        links = {os.readlink(fd) for fd in fds.iterdir()}
    except (FileNotFoundError, PermissionError):
        # A new child can briefly deny fd inspection during exec. Retry
        # within the existing bind deadline and still require ownership.
        return False
    for row in Path("/proc/net/tcp").read_text().splitlines()[1:]:
        fields = row.split()
        if (fields[1] == f"0100007F:{port:04X}" and fields[3] == "0A"
                and f"socket:[{fields[9]}]" in links):
            return True
    return False


def pair(opts, build, work, case, pairing, expected):
    otp = opts.otp
    erts = next(otp.glob("erts-*/bin"))
    children = []
    with socket.socket() as sock:
        sock.bind((LOOP, 0))
        port = sock.getsockname()[1]
    env = dict(PATH=f"{otp}/bin:/usr/bin:/bin", ERL_EPMD_PORT=str(port),
               LANG="C.UTF-8", ERL_CRASH_DUMP="/dev/null", ROOTDIR=str(otp),
               EMU="beam", PROGNAME="erl", HOME=str(work), TMPDIR=str(work), SLOW=str(SLOW))

    def registered(*names):
        require(epmd.poll() is None, "epmd-lost")
        with socket.create_connection((LOOP, port), timeout=1 * SLOW) as s:
            s.sendall(b"\x00\x01n")
            data = s.makefile("rb").read(4096)
        require(int.from_bytes(data[:4], "big") == port, "epmd-port")
        return sorted(line.split()[1] for line in data[4:].splitlines()) == sorted(names)

    def node(role, engine):
        require(epmd.poll() is None, "epmd-lost")
        home = work / role
        home.mkdir(exist_ok=True)
        sched = "2" if engine == "e" else opts.schedulers
        count = [] if sched == "default" else ["+S", f"{int(sched)}:{int(sched)}"]
        args = [erts / "erlexec", *count, "-noshell", "-noinput", "-pa", build,
                "-name", role + "@127.0.0.1", "-start_epmd", "false", "-nocookie",
                "-kernel", "inet_dist_use_interface", "{127,0,0,1}"]
        if engine == "b":
            args += ["-proto_dist", "bloom"]
        args += ["-s", "resilience", role, case]
        proc = sp.Popen(args, cwd=home, stdout=sp.PIPE, stderr=sp.STDOUT,
                        env=dict(env, BLOOM_JIT=opts.jit, HOME=str(home), TMPDIR=str(home),
                                 BINDIR=str(build if engine == "b" else erts)))
        children.append(proc)
        events = queue.Queue()
        threading.Thread(target=scan, args=(proc.stdout, events), daemon=True).start()
        return proc, events

    def start():
        proc, events = node("server", pairing[1])
        require(events.get(timeout=20 * SLOW) == "READY", "startup")
        return proc

    got = []
    try:
        epmd = sp.Popen([otp / "bin/epmd", "-address", LOOP, "-port", str(port)],
                        env=env, cwd=work, stdout=sp.DEVNULL, stderr=sp.DEVNULL)
        children.append(epmd)
        until(lambda: owns_listener(epmd, port), "epmd-bind")
        server = start()
        require(registered(b"server"), "registration")
        client, events = node("client", pairing[0])
        deadline = time.monotonic() + 65 * SLOW
        for key in expected:
            event = events.get(timeout=max(.01, deadline - time.monotonic()))
            if event and event.startswith("line ") and event.split()[1].isdigit():
                raise RuntimeError(event)
            require(event == key, f"expected {key}, received {event!r}")
            got.append(event)
            if key == "freeze":
                server.send_signal(signal.SIGSTOP)
                # Wait for the whole thread group to stop before submitting requests.
                def stopped():
                    pid, status = os.waitpid(server.pid, os.WUNTRACED | os.WNOHANG)
                    return pid == server.pid and os.WIFSTOPPED(status)

                until(stopped, "stop")
            elif key == "pending":
                require(server.poll() is None, "early-exit")
                server.kill()
                require(server.wait(timeout=3 * SLOW) == -signal.SIGKILL, "kill")
            elif key == "resume":
                server.send_signal(signal.SIGCONT)
            elif key == "stopped":
                require(server.wait(timeout=3 * SLOW) == 0, "halt")
                until(lambda: registered(b"client"), "unregister")
            elif key in ("restart", "replace"):
                until(lambda: registered(b"client"), "unregister")
                server = start()
                require(registered(b"client", b"server"), "reregister")
            if key in ("freeze", "stopped", "restart", "replace"):
                (work / "client" / key).touch()
        require(events.get(timeout=4 * SLOW) is None and client.wait(timeout=3 * SLOW) == 0, "client-exit")
        until(lambda: registered(b"server"), "client-cleanup")
        require(server.poll() is None, "server-exit")
        server.terminate()
        require(server.wait(timeout=5 * SLOW) in (0, -signal.SIGTERM), "termination")
        until(lambda: registered(), "server-cleanup")
        return got
    except (RuntimeError, queue.Empty, sp.TimeoutExpired, OSError) as exc:
        reason = str(exc) if isinstance(exc, RuntimeError) else type(exc).__name__
        print(case, pairing, "failed after", len(got), reason, "expected", expected, "actual", got, flush=True)
        return None
    finally:
        for proc in reversed(children):
            if proc.poll() is None:
                proc.kill()
            proc.wait()


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for flag in ("otp", "vm"):
        parser.add_argument("--" + flag, type=lambda s: Path(s).resolve(), required=True)
    parser.add_argument("--cases", nargs="+", choices=CASES, default=list(CASES))
    parser.add_argument("--schedulers", default="1", help="Bloom scheduler count or default")
    parser.add_argument("--jit", choices=("off", "on"), default="off")
    opts = parser.parse_args()
    passed = failed = checks = refs = 0
    cache = HERE.parents[1] / ".cache"
    cache.mkdir(exist_ok=True)
    with tempfile.TemporaryDirectory(dir=cache) as directory:
        build = Path(directory)
        erts = next(opts.otp.glob("erts-*/bin"))
        for helper in ("erl_child_setup", "inet_gethost"):
            (build / helper).symlink_to(erts / helper)
        (build / "beam.smp").symlink_to(opts.vm)
        sp.run([opts.otp / "bin/erlc", "+deterministic", "-o", build, SRC / "bloom_dist.erl",
                HERE / "dist_probe.erl", HERE / "resilience.erl"], check=True, timeout=45,
               cwd=build, env=dict(PATH="/usr/bin:/bin", HOME=directory, TMPDIR=directory,
                                   ERL_ROOTDIR=str(opts.otp), ERL_FLAGS="+S 2:2",
                                   ERL_CRASH_DUMP="/dev/null"))
        for case in opts.cases:
            for pairing in ("ee", "be", "eb", "bb"):
                with tempfile.TemporaryDirectory(dir=build) as sub:
                    got = pair(opts, build, Path(sub), case, pairing, CASES[case] + ["done"])
                if pairing == "ee":
                    expected = got
                    if not expected:
                        failed += 1
                        print(case, "INVALID reference", flush=True)
                        continue
                    refs += 1
                    print(case, pairing, "REFERENCE", len(got), flush=True)
                elif expected and got == expected:
                    passed += 1
                    checks += len(got)
                    print(case, pairing, "PASS", len(got), flush=True)
                else:
                    print(case, pairing, "FAIL", "reference", expected, "actual", got, flush=True)
                    failed += 1
    print(f"{refs} references, {passed} matched, {failed} failed, {checks} matching markers")
    return int(failed != 0)


if __name__ == "__main__":
    raise SystemExit(main())
