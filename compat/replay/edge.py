#!/usr/bin/env python3
"""I6 I7 I9 I11 I13. Opt-in controls for closed crew replay with +S 4:4."""
import argparse
import os
from pathlib import Path
import subprocess
import tempfile

from multi import TURN, require, verify

HERE = Path(__file__).resolve().parent
# Expected status, exact stdout, (seed, maximum grant) pairs.
CASES = {
    "blocked": (0, b"result restored\n", ((42, 1_000_000),)),
    "pending_halt": (29, b"", ((0, 1), (42, 37))),
    "binary_retry": (0, b"result retried\n", ((0, 1), (42, 37))),
}


def trace(name, err, seed, budget):
    lines = err.splitlines()
    prefix = f"replay multi-v1 seed={seed}"
    header = f"{prefix} schedulers=4 online=4 external=closed advance=next"
    require(len(lines) >= 3 and lines[0] == header.encode(), "wrong header")
    due = [3_000_000, 5_000_000] if name == "blocked" else []
    now, steps, previous = 1_000_000, 0, 0
    gaps = []
    last = None
    for line in lines[1:-1]:
        turn = TURN.fullmatch(line)
        if turn:
            _, visit, seat, pid, given, ns, _, digest = map(int, turn.groups())
            require(ns == now, "grant at the wrong clock reading")
            if visit - previous > 7:
                gaps.append((previous, visit, seat, ns))
            previous = visit
            last = (visit, pid, given, ns, digest)
        else:
            require(steps < len(due) and last and last[3] == now,
                    f"unexpected line {line!r}")
            now = due[steps]
            steps += 1
            require(line == f"advance={steps} ns={now} next={now}".encode(),
                    "unexpected deadline")
    require(last and last[3] == now and steps == len(due), "missing wake or advance")
    try:
        turns = verify(lines, seed, 4, budget)
    except SystemExit as exc:
        raise SystemExit(f"{exc} visit gaps (from,to,seat,ns)={gaps[:4]}") from None
    visit, pid, given, ns, digest = last
    summary = (f"{prefix} turns={len(turns)} visits={visit} pid={pid} budget={given} "
               f"ns={ns} steps={steps} digest={digest}")
    require(lines[-1] == summary.encode(), "incorrect final grant or summary")
    if name == "blocked":
        middle = [(k, p) for _, k, p, t in turns if t == due[0]]
        after = {p for _, k, p, t in turns if k == 4 and t == due[1]}
        require(middle and all(k == 1 for k, _ in middle), "expected only scheduler one during block")
        parent = middle[0][1]
        require(next((k, p) for _, k, p, t in turns if t == due[1]) == (1, parent),
                "wrong unblock wake")
        require(len(after) == 2 and {p for _, p in middle} - {parent} == after,
                "both pre-bound workers must run during the block and return to four")
    elif name == "pending_halt":
        require(any(k == 2 for _, k, _, _ in turns) and turns[-1][1] == 4,
                "missing loader or halt did not finish on four")
    else:
        first = {}
        for visit, k, p, _ in turns:
            if k == 2:
                first.setdefault(p, visit)
        require(any(k == 4 and p in first and first[p] < v for v, k, p, _ in turns),
                "no caller on both loader queues")


def run(label, cmd, work, env, status=0):
    try:
        p = subprocess.run(cmd, cwd=work, env=env, stdin=subprocess.DEVNULL,
                           capture_output=True, timeout=30)
    except subprocess.TimeoutExpired:
        raise SystemExit(f"{label} timed out after 30 s") from None
    require(p.returncode == status,
            f"{label} status {p.returncode}, expected {status}, "
            f"stdout={p.stdout[:160]!r}, stderr tail={p.stderr[-380:]!r}")
    return p.stdout, p.stderr


def check(vm, work, names):
    env = {k: os.environ[k] for k in ("PATH", "LANG", "LC_ALL", "LD_LIBRARY_PATH") if k in os.environ}
    env.update(HOME=str(work), BLOOM_JIT="off", ERL_CRASH_DUMP=os.devnull)
    erl = ["erl", "+S", "4:4", "-noshell", "-kernel", "logger_level", "emergency", "-pa", work]
    query = ('emu = erlang:system_info(emu_flavor), "29" = erlang:system_info(otp_release), '
             'io:format("~s~n~s~n",[code:root_dir(),erlang:system_info(version)]), '
             '[io:format("~s~n",[code:lib_dir(App,ebin)]) || App <- [erts,kernel,stdlib]], '
             'halt().')
    info, _ = run("stock", [*erl, "-eval", query], work, env)
    root, version, *libraries = info.decode().splitlines()
    # spawn_opt/2 is an Erlang wrapper in the stock erlang module.
    require(len(libraries) == 3 and all(Path(p).is_dir() for p in libraries),
            "missing OTP library directories")
    paths = [arg for directory in libraries for arg in ("-pa", directory)]
    markers = (Path(root) / "releases/29/OTP_VERSION", Path(root) / "OTP_VERSION")
    patch = next((p.read_text().strip() for p in markers if p.is_file()), None)
    require(patch == "29.1.2", "expected stock OTP 29.1.2 emu")
    run("compile", [Path(root) / "bin/erlc", "+strip_types", "-o", work,
                    HERE / "edge_probe.erl", HERE / "edge_target.erl"], work, env)
    failures = []
    for name in names:
        status, expected, pairs = CASES[name]
        expr = f'V = edge_probe:{name}(), io:format("result ~w~n",[V]), halt(0).'
        try:
            stock, _ = run("stock", [*erl, "-eval", expr], work, env, status)
            require(stock == expected, f"stock output {stock!r}, expected {expected!r}")
        except SystemExit as exc:
            failures.append(f"{name} {exc}")
            continue
        for seed, budget in pairs:
            label = f"{name} seed={seed} budget={budget}"
            cmd = [vm, *paths, "+S", "4:4", "--otp", "29", version, "--budget", str(budget),
                   "-pa", work, "edge_probe", name]
            inputs = dict(env, BLOOM_REPLAY_MULTI="1", BLOOM_REPLAY_SEED=str(seed),
                          BLOOM_REPLAY_TRACE="1", BLOOM_REPLAY_EXTERNAL="closed")
            try:
                out, err = run("closed", cmd, work, inputs, status)
                require(out == stock, f"closed output {out!r}, expected {stock!r}")
                require((out, err) == run("repeat", cmd, work, inputs, status),
                        "closed streams changed on repeat")
                trace(name, err, seed, budget)
                print(label, "closed passed", flush=True)
            except SystemExit as exc:
                failures.append(f"{label} closed {exc}")
            try:
                out, err = run("threaded", cmd, work, env, status)
                require(out == stock, f"threaded output {out!r}, expected {stock!r}")
                require(not any(row.startswith(b"replay ") for row in err.splitlines()),
                        "threaded invocation entered replay")
                print(label, "threaded passed", flush=True)
            except SystemExit as exc:
                failures.append(f"{label} threaded {exc}")
    require(not failures, "\n".join(failures))


if __name__ == "__main__":
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("vm", type=lambda p: Path(p).resolve())
    parser.add_argument("--case", choices=CASES, action="append")
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as directory:
        check(args.vm, Path(directory), args.case or CASES)
