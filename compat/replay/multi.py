#!/usr/bin/env python3
"""I1 I7 I8 I9 I13. Closed runs on real scheduler queues, JIT off."""
import argparse
import os
from pathlib import Path
import re
import subprocess
import tempfile

HERE = Path(__file__).resolve().parent
MASK = (1 << 64) - 1
TURN = re.compile(rb"turn=(\d+) visit=(\d+) scheduler=(\d+) pid=(\d+) budget=(\d+) "
                  rb"ns=(\d+) reductions=(\d+) digest=(\d+)")


def require(condition, why):
    if not condition:
        raise SystemExit(why)


def visits(seed, count):
    """Independent reference for the advertised visits, including empty ones."""
    state = seed ^ 0xd1b54a32d192ed03
    while True:
        pool = list(range(1, count + 1))
        while pool:
            state = (state + 0x9e3779b97f4a7c15) & MASK
            x = state
            x = ((x ^ (x >> 30)) * 0xbf58476d1ce4e5b9) & MASK
            x = ((x ^ (x >> 27)) * 0x94d049bb133111eb) & MASK
            i = (x ^ (x >> 31)) % len(pool)
            pool[i], pool[-1] = pool[-1], pool[i]
            yield pool.pop()


def verify(lines, seed, count, budget):
    schedule = visits(seed, count)
    turns = []
    previous = reductions = digest = 0
    for line in lines:
        if not line.startswith(b"turn="):
            continue
        match = TURN.fullmatch(line)
        require(match, f"malformed turn {line!r}")
        turn, visit, seat, pid, given, ns, spent, recorded = map(int, match.groups())
        require(turn == len(turns) + 1 and previous < visit <= previous + 2 * count - 1,
                f"missing turn or excessive delay {line!r}")
        for _ in range(previous, visit):
            expected = next(schedule)
        require(seat == expected and pid > 0 and 0 < given <= budget and spent >= reductions,
                f"unexpected grant {line!r}")
        for w in (visit, seat, pid, given, ns, spent):
            digest = ((digest ^ w) * 0x9e3779b97f4a7c15) & MASK
            digest = ((digest << 29) | (digest >> 35)) & MASK
        require(recorded == digest, f"bad digest {line!r}")
        previous, reductions = visit, spent
        turns.append((visit, seat, pid, ns))
    require(turns and lines[-1].startswith(
        f"replay multi-v1 seed={seed} turns={len(turns)} visits={previous} ".encode())
        and lines[-1].endswith(f" digest={digest}".encode()), "missing or incorrect summary")
    return turns


def check(vm, work):
    env = {k: os.environ[k] for k in ("PATH", "LANG", "LC_ALL", "LD_LIBRARY_PATH") if k in os.environ}
    env.update(HOME=str(work), BLOOM_JIT="off", ERL_CRASH_DUMP=os.devnull)
    subprocess.run(["erlc", "+strip_types", "-o", work, HERE / "multi_probe.erl",
                    HERE / "clock_probe.erl"], cwd=work, env=env, check=True)

    def run(name, seed=42, count=2, budget=37, status=0, steps=None, switch="1",
            external="closed", module="multi_probe", trace="1", boot=False):
        inputs = dict(env, BLOOM_REPLAY_SEED=str(seed), BLOOM_REPLAY_TRACE=trace,
                      BLOOM_REPLAY_EXTERNAL=external)
        if switch is not None:
            inputs["BLOOM_REPLAY_MULTI"] = switch
        if steps is not None:
            inputs["BLOOM_ADVANCE_MS"] = steps
        command = [vm, "-pa", work, "--budget", str(budget), "--schedulers", str(count), module, name]
        if boot:
            # Only runtime_version's presence check should run before refusal.
            bindir = work / "erts-17.0"
            (bindir / "preloaded").mkdir(parents=True, exist_ok=True)
            (bindir / "preloaded/erl_init.beam").touch()
            command = [vm, "-S2", "--", "-root", work, "-bindir", bindir]
        p = subprocess.run(command, cwd=work, env=inputs, stdin=subprocess.DEVNULL,
                           capture_output=True, timeout=30)
        require(p.returncode == status, f"{name} seed={seed} status={p.returncode}, "
                f"expected {status}, stdout={p.stdout[:160]!r}, stderr tail={p.stderr[-500:]!r}")
        return p.stdout, p.stderr

    def twice(name, seed=42, count=2, budget=37, **kwargs):
        out, err = run(name, seed, count, budget, **kwargs)
        require((out, err) == run(name, seed, count, budget, **kwargs),
                f"{name} seed={seed} did not reproduce")
        lines = err.splitlines()
        return out, lines, verify(lines, seed, count, budget)

    # At budget one preemption lengths are fixed. A different winner
    # therefore requires a different interleaving of the two bound workers.
    winners = set()
    for seed in range(16):
        out, lines, turns = twice("race", seed, budget=1)
        winners.add(b"".join(out.split()))
        require({k for _, k, _, ns in turns if ns == 3_000_000} == {1, 2}, "missing bound worker")
        if seed == 0:
            plain, quiet = run("race", seed, budget=1, trace="0")
            require(plain == out and quiet.splitlines() == [lines[0], lines[-1]], "trace perturbed run")
    require(winners == {b"result{1,2}", b"result{2,1}"}, f"missing winner {winners!r}")

    out, _, turns = twice("progress", count=4, budget=7)
    require(out.strip() == b"result ok", "a pinned worker failed to finish")
    busy = [(v, k, p) for v, k, p, ns in turns if ns == 3_000_000]
    require(len(busy) >= 36, "too little contention")
    start = (1 - busy[0][0]) % 4
    owners = {}
    for i, (visit, seat, pid) in enumerate(busy[start:start + 32]):
        require(visit == busy[start][0] + i and owners.setdefault(seat, pid) == pid,
                "missed grant or migrated bound worker under contention")
    require(len(set(owners.values())) == 4, "missing worker under contention")

    out, _, _ = twice("rebind")
    require(out.strip() == b"result ok", "worker failed to migrate and unbind")
    out, lines, _ = twice("timers")
    require(out.strip() == b"result ok" and sum(t.startswith(b"advance=") for t in lines) == 2,
            "cross-queue timers")
    out, _, _ = twice("script", module="clock_probe", steps="0,2,5")
    require(out.strip() == b"result ok", "script failed")
    for name, module, status, steps, reason in (
            ("failure", "multi_probe", 1, None, b"replayed"),
            ("stuck", "clock_probe", 1, None, b"stuck"),
            ("script", "clock_probe", 2, "2", b"advance script exhausted"),
            ("external", "multi_probe", 2, None, b"refused external input")):
        out, lines, _ = twice(name, module=module, status=status, steps=steps)
        require(reason in (out if status == 1 else b"\n".join(lines)), f"{name} missing failure")

    for opts, reason in ((dict(switch=None), b"one scheduler"), (dict(switch="0"), b"one scheduler"),
                         (dict(switch="bad"), b"expected"), (dict(count=1), b"requires closed"),
                         (dict(external="live"), b"requires closed"), (dict(boot=True), b"requires closed"),
                         (dict(steps="-1"), b"expected"), (dict(seed="bad"), b"expected")):
        out, err = run("race", status=2, **opts)
        require(not out and reason in err and b"turn=" not in err, f"missing refusal {opts}")
    print("closed multi-scheduler replay passed, both bound workers won at budget one")


def main():
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("vm", type=lambda p: Path(p).resolve())
    args = parser.parse_args()
    with tempfile.TemporaryDirectory() as directory:
        check(args.vm, Path(directory))


if __name__ == "__main__":
    main()
