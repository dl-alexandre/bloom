#!/usr/bin/env python3
"""I6 I7 I9 I11 I13. Opt-in stock emu, threaded and closed crew comparison."""
import argparse
import os
from pathlib import Path
import subprocess
import tempfile

from multi import TURN, require, verify

HERE = Path(__file__).resolve().parent
# Entry, total, online, exit status, answer, closed deadline in ns (if any).
CASES = (
    ("publish", 2, 2, 0, "published", 3_000_000),
    ("publish", 4, 2, 0, "published", 3_000_000),
    ("retry", 4, 2, 1, "recovered", None),
    ("drain", 4, 1, 0, "drained", 4_000_000),
    ("drain", 4, 2, 0, "drained", 4_000_000),
    ("shutdown", 4, 2, 23, None, 3_000_000),
)
GRANTS = ((0, 1), (42, 37))


def run(label, command, work, env, status=0):
    try:
        p = subprocess.run(command, cwd=work, env=env, stdin=subprocess.DEVNULL,
                           capture_output=True, timeout=30)
    except subprocess.TimeoutExpired:
        raise SystemExit(f"{label} timed out after 30 s") from None
    require(p.returncode == status, f"{label} status {p.returncode}, expected {status}")
    return p.stdout, p.stderr


def result(label, out, case):
    _, total, online, status, tag, _ = case
    if tag is None:
        require(not out, f"{label} unexpected output before halt")
        return status, None
    kind = "result" if status == 0 else "exit"
    # Only the optional spaces after tuple commas differ between printers.
    expected = f"{kind} {{{tag},{total},{online}}}\n".encode()
    require(out.replace(b", ", b",") == expected, f"{label} expected {expected!r}")
    return status, out.replace(b", ", b",")


def trace(label, err, case, seed, budget):
    name, total, online, _, _, due = case
    lines = err.splitlines()
    header = (f"replay multi-v1 seed={seed} schedulers={total} online={online} "
              "external=closed advance=next").encode()
    require(lines and lines[0] == header, f"{label} missing crew configuration")
    try:
        turns = verify(lines, seed, total, budget)
    except SystemExit as exc:
        raise SystemExit(f"{label} {exc}") from None
    # Verify the exact advance and its position, including all the readings
    # on each side. The retry case has no deadline to drive the host.
    now = 1_000_000
    steps = 0
    for i, line in enumerate(lines[1:-1], 2):
        turn = TURN.fullmatch(line)
        if turn:
            _, visit, seat, pid, given, ns, _, digest = map(int, turn.groups())
            require(ns == now, f"{label} stale clock at line {i}")
            # drain temporarily opens all queues, then restores its initial
            # count after the worker exits. Only its wake must run on one.
            if name != "drain" or steps:
                require(seat <= online, f"{label} offline execution at line {i}")
        else:
            require(due and not steps and line == f"advance=1 ns={due} next={due}".encode(),
                    f"{label} unexpected trace line {i}")
            now, steps = due, 1
    require(steps == int(due is not None) and turns[-1][3] == now,
            f"{label} missed deadline or no turn after it")
    if name in ("drain", "shutdown"):
        _, seat, pid_after, _ = next(t for t in turns if t[3] == due)
        owner = total if name == "drain" else online
        require(any(k == owner and pid == pid_after and ns < due for _, k, pid, ns in turns),
                f"{label} first wake did not resume the pinned timer owner")
        require(seat == (1 if name == "drain" else online), f"{label} wrong wake scheduler")
    seats = {k for _, k, _, _ in turns}
    pinned = {online} if name == "shutdown" else {1, total if name == "drain" else online}
    require(pinned <= seats, f"{label} missing pinned scheduler")
    summary = (f"replay multi-v1 seed={seed} turns={len(turns)} visits={visit} "
               f"pid={pid} budget={given} ns={now} steps={steps} digest={digest}").encode()
    require(lines[-1] == summary, f"{label} incorrect final grant or clock")


def check(vm, work):
    env = {k: os.environ[k] for k in ("PATH", "LANG", "LC_ALL", "LD_LIBRARY_PATH") if k in os.environ}
    env.update(HOME=str(work), BLEAM_JIT="off", ERL_CRASH_DUMP=os.devnull)
    erl = ["erl", "-noshell", "-kernel", "logger_level", "emergency", "-pa", work]
    query = ('emu = erlang:system_info(emu_flavor), "29" = erlang:system_info(otp_release), '
             'io:format("~s~n~s~n",[code:root_dir(),erlang:system_info(version)]), '
             '[io:format("~s~n",[code:lib_dir(App,ebin)]) || App <- [erts,kernel,stdlib]], '
             'halt().')
    info, _ = run("OTP 29 emu check", [*erl, "+S", "1:1", "-eval", query], work, env)
    root, version, *libraries = info.decode().splitlines()
    # spawn_opt/2 is an Erlang wrapper in the stock erlang module.
    require(len(libraries) == 3 and all(Path(p).is_dir() for p in libraries),
            "missing OTP library directories")
    paths = [arg for directory in libraries for arg in ("-pa", directory)]
    markers = (Path(root) / "releases/29/OTP_VERSION", Path(root) / "OTP_VERSION")
    patch = next((p.read_text().strip() for p in markers if p.is_file()), None)
    require(patch == "29.1.2", "expected stock OTP 29.1.2 emu on PATH")
    # Keep the replacement out of the module path. Its bytes enter through
    # the probe literal, without file I/O from a closed guest.
    erlc = Path(root) / "bin" / "erlc"
    variant = work / "variant"
    variant.mkdir()
    target = HERE / "parity_target.erl"
    run("compile replacement", [erlc, "+strip_types", "-DREPLACEMENT", "-o", variant, target],
        work, env)
    data = (variant / "parity_target.beam").read_bytes()
    literal = ",".join(map(str, data))
    (work / "parity_replacement.hrl").write_text(f"-define(REPLACEMENT_BEAM, <<{literal}>>).\n")
    run("compile probes", [erlc, "+strip_types", "-I", work, "-o", work,
                           HERE / "parity_probe.erl", target], work, env)
    for case in CASES:
        name, total, online, status, _, _ = case
        count = f"{total}:{online}"
        label = f"{name} +S {count}"
        # Give an explicit exit the same status and spelling as the direct CLI.
        # Errors, throws and other exit reasons cannot pass as the expected exit.
        expr = (f'try parity_probe:{name}() of V -> io:format("result ~w~n",[V]), halt(0) '
                'catch exit:E -> io:format("exit ~w~n",[E]), halt(1) end.')
        stock, _ = run(f"{label} stock", [*erl, "+S", count, "-eval", expr], work, env, status)
        expected = result(f"{label} stock", stock, case)
        for seed, budget in GRANTS:
            cmd = [vm, *paths, "+S", count, "--otp", "29", version, "--budget", str(budget),
                   "-pa", work, "parity_probe", name]
            normal = f"{label} threaded budget={budget}"
            out, err = run(normal, cmd, work, env, status)
            require(not any(line.startswith(b"replay ") for line in err.splitlines()),
                    f"{normal} entered replay")
            require(result(normal, out, case) == expected, f"{normal} differs from stock")
            closed = f"{label} closed budget={budget} seed={seed}"
            inputs = dict(env, BLEAM_REPLAY_MULTI="1", BLEAM_REPLAY_SEED=str(seed),
                          BLEAM_REPLAY_TRACE="1", BLEAM_REPLAY_EXTERNAL="closed")
            out, err = run(closed, cmd, work, inputs, status)
            require(result(closed, out, case) == expected, f"{closed} differs from stock")
            trace(closed, err, case, seed, budget)
            require((out, err) == run(closed, cmd, work, inputs, status),
                    f"{closed} output or trace changed on repeat")
        print(label, "passed", flush=True)


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("vm", type=lambda p: Path(p).resolve())
    with tempfile.TemporaryDirectory() as directory:
        check(parser.parse_args().vm, Path(directory))
