#!/usr/bin/env python3
"""Code that is replaced while its machine code runs: a module is loaded in many versions, on OTP and on this project's VM with compiled code.

    VM=path compat/jit/reload.py [--versions 12] [--checks]

Of each version a process waits in the middle of a function, a fun is kept, and a loop runs hot. Then the next version comes, the old
process goes on in the old code, and a purge ends whatever still needs it. Says how often both agree, and how many times machine code was unloaded.
"""
import argparse, glob, os, re, shutil, subprocess, sys, tempfile

VERSION = """-module(renewed).
-export([version/0, sum/2, adder/1, wait/2, tail/2, others/1]).
version() -> VERSION.
sum(0, A) -> A;
sum(N, A) -> sum(N - 1, A + N rem (VERSION + 1)).
adder(K) -> fun(X) -> twice(X) + K * VERSION end.
twice(X) -> X * 2.
wait(P, N) -> X = part(P, N), {VERSION, X, sum(1000, 0)}.
part(P, 0) -> P ! {self(), waits}, receive go -> VERSION end;
part(P, N) -> 1 + part(P, N - 1).
tail(P, N) -> P ! {self(), sum(N, 0)}, receive old -> tail(P, N); new -> renewed:tail(P, N); stop -> {stopped, VERSION} end.
others(N) -> [renewed:sum(I, 0) || I <- lists:seq(1, N)].
"""
DRIVER = """-module(reload).
-export([start/0]).
start() -> start(1, none), say(done, renewed:version()), 0.
start(N, _) when N > COUNT -> ok;
start(N, Old) ->
    {module, renewed} = code:load_binary(renewed, "renewed", reload_texts:get(N)),
    say(loaded, {N, renewed:version(), renewed:sum(20000, 0), renewed:others(30)}),
    after_load(N, Old),
    Me = self(),
    F = renewed:adder(N * 100),
    {W, WR} = spawn_monitor(fun() -> exit(renewed:wait(Me, 20)) end), got(W),
    {L, LR} = spawn_monitor(renewed, wait, [Me, 5]), got(L),
    {T, TR} = spawn_monitor(fun() -> exit(renewed:tail(Me, 300)) end), got(T),
    say(fun_now, F(N)),
    start(N + 1, {N, F, {W, WR}, {L, LR}, {T, TR}}).
after_load(_, none) -> ok;
after_load(N, {O, F, {W, WR}, {_, LR}, {T, TR}}) ->
    say(old_fun, {O, catch F(5)}),
    T ! old, say(old_tail, got(T)),
    W ! go, say(old_waits, ended(WR)),
    case N rem 3 of 0 -> T ! new, say(new_tail, got(T)), say(soft, code:soft_purge(renewed)); _ -> ok end,
    say(purge, code:purge(renewed)),
    say(killed, ended(LR)),
    case N rem 3 of 0 -> T ! stop; _ -> ok end,
    say(tail_end, ended(TR)),
    say(gone_fun, try F(5) catch C:R -> {C, element(1, R)} end),
    say(again, renewed:sum(5000, 0)).
got(P) -> receive {P, X} -> X after 5000 -> late end.
ended(R) -> receive {'DOWN', R, _, _, Why} -> Why after 5000 -> late end.
say(What, X) -> erlang:display({What, X}).
"""


def main():
    a = argparse.ArgumentParser()
    a.add_argument("--versions", type=int, default=12)
    a.add_argument("--checks", action="store_true")
    a = a.parse_args()
    work = tempfile.mkdtemp(prefix="jit-reload-")
    try:
        with open(f"{work}/reload.erl", "w") as f: f.write(DRIVER.replace("COUNT", str(a.versions)))
        with open(f"{work}/text", "w") as f: f.write(VERSION)
        code = """{ok, T} = file:read_file("text"), Bin = fun(N) -> ok = file:write_file("renewed.erl", string:replace(T, "VERSION", integer_to_list(N), all)), {ok, _, B} = compile:file("renewed", [binary]), B end,
            ok = file:write_file("reload_texts.erl", ["-module(reload_texts).\\n-export([get/1]).\\n", lists:join(";\\n", [io_lib:format("get(~p) -> ~w", [N, Bin(N)]) || N <- lists:seq(1, %d)]), ".\\n"]),
            {ok, _} = compile:file("reload_texts"), {ok, _} = compile:file("reload"), io:format("~s ~s ~s~n", [code:root_dir(), erlang:system_info(otp_release), erlang:system_info(version)]), halt().""" % a.versions
        root, release, version = subprocess.run(["erl", "-noshell", "-eval", code], cwd=work, stdout=subprocess.PIPE, check=True).stdout.decode().strip().split("\n")[-1].rsplit(" ", 2)
        os.remove(f"{work}/renewed.erl")
        # As in compat/otp/boot.py: the programs of the installation, of which only the emulator is another one.
        installed, programs = f"{root}/erts-{version}/bin", os.path.join(work, "bin")
        os.mkdir(programs)
        for p in glob.glob(f"{installed}/*"):
            if not os.path.basename(p).startswith("beam."): os.symlink(p, os.path.join(programs, os.path.basename(p)))

        def run(bindir, flags=()):
            if bindir == programs:
                with open(f"{programs}/beam.smp", "w") as f: f.write(f'#!/bin/sh\nexec "{os.path.abspath(os.environ["VM"])}" {" ".join(flags)} "$@"\n')
                os.chmod(f"{programs}/beam.smp", 0o755)
            environment = {**os.environ, "ROOTDIR": root, "BINDIR": bindir, "EMU": "beam", "PROGNAME": "erl", "BLEAM_JIT": os.environ["BLEAM_JIT" if "BLEAM_JIT" in os.environ else "BLOOM_JIT"] if os.getenv("HOT_MATRIX") else "check" if a.checks else "on", "BLEAM_JIT_STATS": "1"}
            program = "{_, R} = spawn_monitor(reload, start, []), receive {'DOWN', R, _, _, _} -> halt() end."
            done = subprocess.run([f"{bindir}/erlexec", "-noshell", "-eval", program], cwd=work, env=environment, stdin=subprocess.DEVNULL, stdout=subprocess.PIPE, stderr=subprocess.PIPE, timeout=500)
            return done.stdout.decode("utf8", "replace").replace("\r", "").strip().split("\n"), done.stderr.decode("utf8", "replace")

        erl, _ = run(installed)
        if not erl[-1].startswith("{done,"): sys.exit("the program does not reach its end on OTP")
        wrong = lines = 0
        for flags in ([], ["--budget", "7"], ["--heap", "0"]):
            here, said = run(programs, flags)
            native = re.search(r"jit: .*", said)
            print(flags or "as usual", native and native[0])
            lines += len(erl)
            if len(here) != len(erl): wrong += 1; print(f"{len(here)} lines instead of {len(erl)}; the last: {here[-1][:300]} {said[:500]}")
            for x, y in zip(erl, here):
                if x != y: wrong += 1; print("OTP ", x[:300]); print("here", y[:300])
        print(f"{lines} lines about {a.versions} versions compared with OTP {release}: {wrong} differences")
        sys.exit(1 if wrong else 0)
    finally: shutil.rmtree(work)


if __name__ == "__main__": main()
