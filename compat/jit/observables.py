#!/usr/bin/env python3
"""VM=path python3 compat/jit/observables.py

A loan for compiled code must not grow the process heap. Check both word and byte
capacity, and that a loop that never grows its empty heap still enters machine code.
"""
import os, pathlib, re, subprocess, tempfile

SOURCE = """-module(observe).
-export([start/0, pure/0]).

pure() -> sum(50000, 0).
sum(0, A) -> A;
sum(N, A) -> sum(N - 1, A + N).

start() ->
    1250025000 = pure(),
    erlang:display(process_info(self(), garbage_collection_info)),
    L = make(65, []),
    erlang:display(process_info(self(), garbage_collection_info)),
    erlang:display(erlang:phash2(L)),
    B = bins(22, []),
    D = [integer_to_binary(I) || I <- L],
    erlang:display(erlang:phash2(D)),
    R = make_ref(),
    true = erlang:system_info({allocator_sizes, R, [eheap_alloc]}),
    receive {R, _, Stats} -> erlang:display(Stats) end,
    erlang:display(erlang:phash2(B)),
    ok.
make(0, L) -> L;
make(N, L) -> make(N - 1, [N | L]).
bins(0, L) -> L;
bins(N, L) -> bins(N - 1, [<<N:64>> | L]).
"""


def run(work, function, mode):
    flags = ["--plain"] if mode == "plain" else []
    env = {**os.environ, "BLOOM_JIT": "off" if flags else mode, "BLOOM_JIT_STATS": "1"}
    command = [os.environ["VM"], "-pa", work, "--stats", *flags, "observe", function]
    done = subprocess.run(command, capture_output=True, env=env, check=True, timeout=30)
    spent = re.search(rb"(\d+) reductions", done.stderr)
    entered = re.search(rb"entered (\d+) times", done.stderr)
    if not spent or not done.stdout.endswith(b"result 1250025000\n" if function == "pure" else b"result ok\n"):
        raise SystemExit(f"{function} {mode}: {done.stdout!r} {done.stderr!r}")
    if mode in ("on", "check"):
        if not entered or not int(entered[1]) or b"0 refused" not in done.stderr or b"compiled code has ended" in done.stderr:
            raise SystemExit(f"{function} {mode}: no reliable compiled execution: {done.stderr!r}")
    elif entered:
        raise SystemExit(f"{function} {mode}: unexpected compiled execution")
    print(function, mode, int(spent[1]), "reductions,", int(entered[1]) if entered else 0, "compiled entries")
    return done.stdout, spent[1]


with tempfile.TemporaryDirectory(prefix="jit-observe-") as work:
    source = pathlib.Path(work, "observe.erl")
    source.write_text(SOURCE)
    subprocess.run(["erlc", "+deterministic", "-o", work, source], check=True)
    for function in ("pure", "start"):
        plain = run(work, function, "plain")
        for mode in ("off", "on", "check"):
            result = run(work, function, mode)
            if result != plain:
                raise SystemExit(f"{function} {mode} differs from --plain\n{result!r}\n{plain!r}")
