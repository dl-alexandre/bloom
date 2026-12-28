#!/usr/bin/env python3
"""VM=path python3 compat/jit/callbacks.py

I13. Compare Enum predicates, zone shifts and map construction with OTP. Needs Elixir.
"""
import os, re, subprocess, tempfile
from pathlib import Path

PREDICATE = """-module(predicate).
-export([keep/1]).
keep(K) -> fun(<<X:64>>) -> X rem 7 == (K + VERSION) rem 7 end.
"""

DRIVER = """-module(callbacks).
-export([start/0, observe/0, time_zone_period_from_utc_iso_days/2, negate/1]).

time_zone_period_from_utc_iso_days({Days, _}, _) ->
    Periods = [{D, (D rem 9 - 4) * 1800} || D <- lists:seq(745000, 700000, -250)],
    {_, Offset} = 'Elixir.Enum':find(Periods, fun({From, _}) -> Days >= From end),
    {ok, #{zone_abbr => <<"L">>, utc_offset => Offset, std_offset => 0}}.

shift(T) ->
    U = 'Elixir.DateTime':'from_unix!'(T),
    D = 'Elixir.DateTime':'shift_zone!'(U, <<"Local">>, ?MODULE),
    lists:sort(maps:to_list(D)).

negate(X) -> -X.
nested(X, N) ->
    'Elixir.Enum':find([1,2,3], fun(I) ->
        case X of N -> error({failed, I}); _ -> X rem 5 == I end
    end).

load(N) ->
    {ok, B} = file:read_file(integer_to_list(N) ++ ".bin"),
    {module, predicate} = code:load_binary(predicate, "predicate", B).

observe() ->
    [begin
         Map = fields(N, -I),
         say({N, erlang:phash2(Map), process_info(self(), [reductions, memory, garbage_collection_info])})
     end || I <- lists:seq(1,8), N <- lists:seq(2,33)],
    ok.

prefix(L, K) ->
    'Elixir.Enum':find(L, fun({X, _}) -> K >= X end).
strict(L, K) ->
    'Elixir.Enum':find(L, fun({_, X}) -> K < X end).

start() ->
    %% An unsorted prefix, duplicate keys and changing captures. A
    %% rejected prefix says nothing about the next candidate.
    L = [{15,1},{20,2},{9,3},{9,4},{11,7},{3,8},{-5,12}],
    [begin
         say(prefix(L, K)),
         say(prefix(L, K + 1)),
         say(prefix(L, K - 4)),
         say(strict(L, K)),
         say(strict(L, K - 1))
     end || K <- [7, 7, 8, 14, 9, -6, 11, 20, 100, -(1 bsl 59), 1 bsl 59]],
    [say(shift(T)) || T <- lists:seq(1600000000, 1800000000, 3571191)],
    [say(try negate(X) catch C:R:S -> {C,R,S} end)
        || X <- [0,42,-1,-(1 bsl 59),1 bsl 91,3.5,wrong]],
    [say(try 'Elixir.Enum':filter(lists:seq(1,12), fun(X) -> nested(X,N) end)
         catch C:R:S -> {C,R,S} end) || N <- lists:seq(0,12)],
    [say(fields(N, N+10)) || N <- lists:seq(2,33)],
    Rows = [<<I:64>> || I <- lists:seq(1,64)],
    Filter = fun(Needle) -> 'Elixir.Enum':filter(Rows, fun(X) -> X == Needle end) end,
    [say(Filter(<<N:64>>)) || N <- lists:seq(0,65)],
    1 = erlang:trace_pattern({?MODULE, negate, 1}, true, [local]),
    say({negate(23), shift(1700000000)}),
    1 = erlang:trace_pattern({?MODULE, negate, 1}, false, [local]),
    say({negate(23), shift(1700000000)}),
    load(1),
    Old = predicate:keep(2),
    say('Elixir.Enum':filter(Rows, Old)),
    load(2),
    New = predicate:keep(2),
    say('Elixir.Enum':filter(Rows, Old)),
    say('Elixir.Enum':filter(Rows, New)),
    code:purge(predicate),
    say(try 'Elixir.Enum':filter(Rows, Old) catch error:{badfun, F} when F =:= Old -> gone end),
    say('Elixir.Enum':filter(Rows, New)),
    say(done).

say(X) -> erlang:display({answer,X}).
"""


def generate(work):
    for n in (1, 2):
        (work / "predicate.erl").write_text(PREDICATE.replace("VERSION", str(n)))
        subprocess.run(["erlc", "+deterministic", "predicate.erl"], cwd=work, check=True)
        (work / "predicate.beam").rename(work / f"{n}.bin")
    clauses = []
    for n in range(2, 34):
        fields = ", ".join(f"k{i} => X + {i}" for i in reversed(range(n)))
        clauses.append(f"fields({n}, X) -> lists:sort(maps:to_list(#{{{fields}}}))")
    (work / "callbacks.erl").write_text(DRIVER + "\n" + ";\n".join(clauses) + ".\n")
    subprocess.run(["erlc", "+deterministic", "callbacks.erl"], cwd=work, check=True)


def observe(vm, work, root):
    """Heap use, collections and reductions must agree with the interpreter."""
    paths = [arg for app in ("erts", "stdlib", "kernel")
             for path in (Path(root) / "lib").glob(app + "-*/ebin") for arg in ("-pa", path)]
    for flags in ([], ["--heap", "0"], ["--budget", "7"]):
        for mode in ("off", "on", "check"):
            cmd = [vm, "-pa", work, *paths, "--stats", *flags, "callbacks", "observe"]
            env = dict(os.environ, BLOOM_JIT=mode, BLOOM_JIT_STATS="1")
            run = subprocess.run(cmd, cwd=work, env=env, capture_output=True, check=True, timeout=90)
            spent = re.search(rb"(\d+) reductions", run.stderr)
            if mode != "off" and not re.search(rb"0 refused.*entered [1-9]", run.stderr):
                raise SystemExit(f"no compiled observations in {mode} {flags}")
            if not spent or not run.stdout.endswith(b"result ok\n") or run.stdout.count(b"{answer,") != 256:
                raise SystemExit(f"incomplete observations in {mode} {flags}")
            result = run.stdout, spent[1]
            if mode == "off": expected = result
            elif result != expected: raise SystemExit(f"observations differ in {mode} {flags}")
        print(flags or "as usual", "256 observations match, reductions", int(spent[1]))


def main():
    vm = Path(os.environ["VM"]).resolve()
    elixir = subprocess.check_output(["elixir", "-e", "IO.write(:code.lib_dir(:elixir, :ebin))"]).decode()
    system = 'io:format("~s ~s", [code:root_dir(), erlang:system_info(version)]), halt().'
    root, version = subprocess.check_output(["erl", "-noshell", "-eval", system]).decode().rsplit(" ", 1)
    bindir = f"{root}/erts-{version}/bin"
    args = ["-noshell", "-pa", elixir, "-eval",
            "{_,R}=spawn_monitor(callbacks,start,[]), receive {'DOWN',R,_,_,normal} -> halt(); "
            "{'DOWN',R,_,_,Why} -> erlang:display(Why), halt(1) end."]
    with tempfile.TemporaryDirectory() as directory:
        work = Path(directory)
        generate(work)
        observe(vm, work, root)
        expected = subprocess.check_output(["erl", *args], cwd=work).splitlines()
        if expected[-1:] != [b"{answer,done}"] or b"{answer,gone}" not in expected:
            raise SystemExit("incomplete OTP run")
        for mode in ("off", "on", "check"):
            env = dict(os.environ, ROOTDIR=root, BINDIR=bindir, EMU="beam", PROGNAME="erl",
                       BLOOM_JIT=mode, BLOOM_JIT_STATS="1")
            cmd = [vm, "--", "-root", root, "-bindir", bindir, "-progname", "erl", "--",
                   "-home", directory, "--", *args]
            run = subprocess.run(cmd, cwd=work, env=env, capture_output=True, timeout=180)
            if run.returncode or mode != "off" and not re.search(rb"0 refused.*entered [1-9]", run.stderr):
                raise SystemExit(f"{mode} failed: {run.stdout[-500:]!r} {run.stderr[-500:]!r}")
            lines = run.stdout.splitlines()
            if lines != expected:
                i = next((i for i, (a,b) in enumerate(zip(lines, expected)) if a != b), min(len(lines), len(expected)))
                raise SystemExit(f"{mode} line {i+1}: {lines[i:i+1]!r} instead of {expected[i:i+1]!r}")
            print(f"{mode}: {len(lines)} answers match OTP")


if __name__ == "__main__": main()
