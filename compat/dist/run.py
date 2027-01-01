#!/usr/bin/env python3
"""Run the very same probe on each pair. I3, I6, I7, I10 and I11.
Only the protocol carrier and the beam.smp executable change.
"""
import argparse
import os
import pathlib
import queue
import socket
import subprocess as sp
import tempfile
import threading
import time

Path = pathlib.Path
HERE = Path(__file__).resolve().parent
SRC = HERE.parents[1] / "vm/dist"
# A truncated baseline must never count as a match.
CASES = {
    "first_turn": 1,
    "dynamic": 2,
    "controller": 1,
    "bulk": 1,
    "pending": 1,
    "priority": 3,
    "foreign_ref": 1,
    "late": 1,
    "base": 13, "wrong": 2, "hidden": 6, "order": 6, "duplex": 1, "tick": 2,
    "spawn": 8, "edges": 12, "absent": 3, "crash": 7,
    "global": 5, "pg": 3, "rpc": 6, "pubsub": 2, "tls": 13, "untrusted": 2,
}
TLS = {"tls", "untrusted"}
# Multiplies the time limits, for slow builds such as one with ThreadSanitizer.
SLOW = int(os.environ.get("SLOW", "1"))


def scan(stream, events):
    # Avoid forwarding arbitrary VM logs, particularly authentication errors.
    for line in stream:
        if line.startswith(b"RESULT "):
            events.put(line[7:].decode("utf8", "replace").strip())
        elif line.strip() == b"READY":
            events.put("READY")
    events.put(None)


def run_pair(opts, build, work, pairing, case, settings="current"):
    otp = opts.otp
    erts = next(otp.glob("erts-*/bin"))
    with socket.socket() as sock:
        sock.bind(("127.0.0.1", 0))
        port = str(sock.getsockname()[1])
    env = dict(PATH=f"{otp}/bin:/usr/bin:/bin", ERL_EPMD_PORT=port,
               ERL_CRASH_DUMP="/dev/null", LANG="C.UTF-8", ROOTDIR=str(otp),
               EMU="beam", PROGNAME="erl", SLOW=str(SLOW))
    children = []

    def node(role, engine):
        home = work / role
        home.mkdir(exist_ok=True)
        sched = "2" if engine == "e" else opts.schedulers
        count = [] if sched == "default" else ["+S", f"{int(sched)}:{int(sched)}"]
        name = "undefined" if case == "dynamic" and role == "client" else role
        args = [erts / "erlexec", *count, "-noshell", "-noinput", "-pa", build,
                "-name", name + "@127.0.0.1", "-start_epmd", "false", "-nocookie",
                "-kernel", "inet_dist_use_interface", "{127,0,0,1}"]
        if case == "tick":
            args += ["-kernel", "net_ticktime", "4"]
        if case == "pubsub":
            args += ["-pa", opts.pubsub, opts.elixir / "lib/elixir/ebin",
                     opts.elixir / "lib/logger/ebin"]
        prefix = "bloom" if settings == "legacy" else "bleam"
        if case in TLS:
            if engine == "b":
                if settings == "both":
                    # These paths cannot work. The new certificate options must win.
                    args += ["-bloom_public_cert", "missing/public.der", "-bloom_peer_cert", "missing/peer.der"]
                args += ["-proto_dist", prefix + "_tls", f"-{prefix}_public_cert", "public.der",
                         f"-{prefix}_peer_cert", "peer.der"]
            else:
                args += ["-proto_dist", "inet_tls", "-pa", next(otp.glob("lib/ssl-*/ebin")),
                         "-ssl_dist_optfile", HERE / "tls.config", "-probe_role", role]
        elif engine == "b":
            args += ["-proto_dist", prefix]
        args += ["-s", "dist_probe", role, case]
        bindir = str(build if engine == "b" else erts)
        proc = sp.Popen(args, env=dict(env, BLEAM_JIT=opts.jit, BINDIR=bindir, HOME=str(home), TMPDIR=str(home)), cwd=home,
                        stdout=sp.PIPE, stderr=sp.STDOUT)
        children.append(proc)
        events = queue.Queue()
        threading.Thread(target=scan, args=(proc.stdout, events), daemon=True).start()
        return proc, events

    results = []
    try:
        epmd = sp.Popen([otp / "bin/epmd", "-address", "127.0.0.1", "-port", port],
                        env=env, cwd=work, stdout=sp.DEVNULL, stderr=sp.DEVNULL)
        children.append(epmd)
        for _ in range(100):
            if epmd.poll() is not None:
                return ["epmd_failed"]
            with socket.socket() as sock:
                if sock.connect_ex(("127.0.0.1", int(port))) == 0:
                    break
            time.sleep(.01)
        else:
            return ["epmd_timeout"]
        server, events = node("server", pairing[1])
        if events.get(timeout=15 * SLOW) != "READY":
            return ["server_failed"]
        if case in TLS:
            (work / "client").mkdir()
            cert = (work / "server/public.der").read_bytes()
            (work / "client/peer.der").write_bytes(cert if case == "tls" else cert[:-1])
        client, events = node("client", pairing[0])
        deadline = time.monotonic() + 35 * SLOW
        while True:
            line = events.get(timeout=max(.01, deadline - time.monotonic()))
            if line is None:
                break
            results.append(line)
        if client.wait(timeout=2 * SLOW) != 0:
            results.append("client_failed")
        if case == "crash":
            results.append("peer_exit " + str(server.wait(timeout=2 * SLOW)))
        else:
            time.sleep(.12)
            if server.poll() is not None:
                results.append("server_died " + str(server.returncode))
    except (queue.Empty, sp.TimeoutExpired):
        results.append("timeout")
    finally:
        for proc in reversed(children):
            if proc.poll() is None:
                proc.terminate()
            try:
                proc.wait(timeout=.4)
            except sp.TimeoutExpired:
                proc.kill()
                proc.wait()
    return results


def valid_control(case, results):
    """Reject incomplete probes even if a process failure fills the missing slot."""
    if len(results) != CASES[case] or any(
            "timeout" in line or "failed" in line or "server_died" in line for line in results):
        return False
    if case in ("wrong", "untrusted"):
        return results == ["reject false", "nodes []"]
    if case in ("base", "tls"):
        # dist_probe:run(tls) delegates to run(base).
        keys = ("node no_connect connect nodes up registered etf pid disconnect "
                "node_watch down after_disconnect auto").split()
        return ([line.partition(" ")[0] for line in results] == keys
                and "connect true" in results and "auto ok" in results)
    return case != "crash" or "peer_exit 0" in results


def check_aliases(opts, build):
    """Exercise both ends with only the renamed carrier modules on the code path."""
    for case in ("base", "tls", "untrusted"):
        modes = ("current", "legacy", "both") if case == "tls" else ("current", "legacy")
        for mode in modes:
            with tempfile.TemporaryDirectory(dir=build) as sub:
                got = run_pair(opts, build, Path(sub), "bb", case, mode)
            if mode == "current":
                expected = got
                if not valid_control(case, got):
                    raise SystemExit(f"{case}: invalid current distribution control")
            elif got != expected:
                raise SystemExit(f"{case}: {mode} distribution settings changed the result")
            print(case, mode, "PASS", len(got), flush=True)
    return 0


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    for flag in ("otp", "vm", "pubsub", "elixir"):
        parser.add_argument("--" + flag, type=lambda s: Path(s).resolve(),
                            required=flag in ("otp", "vm"))
    selection = parser.add_mutually_exclusive_group()
    selection.add_argument("--cases", nargs="+", choices=CASES, default=list(CASES))
    selection.add_argument("--aliases", action="store_true",
                           help="check deprecated distribution settings against the current Bleam options")
    parser.add_argument("--schedulers", default="1", help="Bleam scheduler count or default")
    parser.add_argument("--jit", choices=("off", "on"), default="off")
    opts = parser.parse_args()
    if not opts.aliases and "pubsub" in opts.cases and not (opts.elixir and opts.pubsub):
        parser.error("pubsub requires --elixir INSTALL_DIR and --pubsub EBIN_DIR")
    passed = failed = checks = 0
    with tempfile.TemporaryDirectory(dir=Path.cwd()) as directory:
        build = Path(directory)
        # Stage 2 starts OTP port programs relative to the emulator directory.
        # Supply the release's helpers while keeping Bleam as the only emulator.
        erts = next(opts.otp.glob("erts-*/bin"))
        for helper in ("erl_child_setup", "inet_gethost"):
            (build / helper).symlink_to(erts / helper)
        (build / "beam.smp").symlink_to(opts.vm)
        sp.run([opts.otp / "bin/erlc", "+deterministic", "-o", build, SRC / "bleam_dist.erl",
                SRC / "bleam_tls_dist.erl", HERE / "dist_probe.erl"], check=True, timeout=45,
               env=dict(PATH="/usr/bin:/bin", HOME=directory, TMPDIR=directory, ERL_ROOTDIR=str(opts.otp),
                        ERL_FLAGS="+S 2:2", ERL_CRASH_DUMP="/dev/null"))
        if opts.aliases:
            return check_aliases(opts, build)
        for case in opts.cases:
            for pairing in ("ee", "be", "eb", "bb"):
                with tempfile.TemporaryDirectory(dir=build) as sub:
                    got = run_pair(opts, build, Path(sub), pairing, case)
                if pairing == "ee":
                    expected = got
                    valid = valid_control(case, got)
                    print(case, pairing, "REFERENCE" if valid else "INVALID", len(got), flush=True)
                elif valid and got == expected:
                    passed += 1
                    checks += len(got)
                    print(case, pairing, "PASS", len(got), flush=True)
                else:
                    failed += 1
                    first = next((i for i, (a, b) in enumerate(zip(got, expected)) if a != b),
                                 min(len(got), len(expected)))
                    print("reference", expected, "actual", got, flush=True)
                    print(case, pairing, "FAIL", len(got), "matched prefix", first, flush=True)
    print(f"{passed} matched pairs, {failed} failed pairs, {checks} matching observations")
    return int(failed != 0)


if __name__ == "__main__":
    raise SystemExit(main())
