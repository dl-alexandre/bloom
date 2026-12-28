#!/usr/bin/env python3
"""I13. Run with VM set and the reference OTP on PATH. Each comparison is made once."""
from reductions import reductions
import sys, glob, os, pathlib, re, subprocess, tempfile

name = sys.argv[1] if len(sys.argv) > 1 else "hot_paths"
expected = {"exits": 100, "query_paths": 162, "hot_paths": 518, "edge": 176, "imported_patterns": 4, "amounts": 87}[name]
here = pathlib.Path(__file__).resolve().parent
vm = os.path.abspath(os.environ["VM"])


def known_badfun(index, stock, actual):
    # OTP 29 repeats the top via1 frame on this non-tail call of a non-fun.
    prefix = '{error,{badfun,not_a_fun},['
    frame = '{exits,via1,2,[{file,"exits.erl"},{line,7}]},'
    return (name == "exits" and index == 6 and stock.startswith(prefix + frame * 2)
            and actual == prefix + stock[len(prefix + frame):])


with tempfile.TemporaryDirectory() as work:
    def run(cmd, **env):
        p = subprocess.run(cmd, cwd=work, env={**os.environ, **env}, capture_output=True)
        if p.returncode:
            raise RuntimeError((p.returncode, p.stdout[-300:], p.stderr[-300:]))
        return p.stdout.decode().splitlines(), p.stderr.decode()

    run(["erlc", "+deterministic", str(here / (name + ".erl"))])
    info = 'io:format("~s ~s ~s~n",[code:lib_dir(),erlang:system_info(otp_release),erlang:system_info(version)]),halt().'
    lib, release, version = run(["erl", "-noshell", "-eval", info])[0][-1].rsplit(" ", 2)
    paths = [x for name in ("erts", "stdlib", "kernel") for d in glob.glob(f"{lib}/{name}-*/ebin") for x in ("-pa", d)]
    otp, _ = run(["erl", "-noshell", "-eval", "{_,R}=spawn_monitor(" + name + ",start,[]),receive {_,R,_,_,normal}->halt(); {_,R,_,_,_}->halt(1) end."])
    assert len(otp) == expected, len(otp)
    wrong = 0
    # With short turns, when a collection happens also determines how much
    # of the next native walk fits. Force the same collection points here.
    for flags in ([], ["--heap", "0"], ["--budget", "7", "--heap", "0"]):
        plain = None
        for mode in ("off", "on", "check"):
            own, stats = run([vm, "-pa", work, *paths, "--otp", release, version, "--stats", *flags,
                              name], BLOOM_JIT=mode, BLOOM_JIT_STATS="1")
            spent, collected = reductions(stats)
            if plain is None:
                plain = spent
            if spent != plain:
                print("non-collection reductions", plain, spent)
                wrong += 1
            print(mode, flags, len(otp), spent, "collection", collected, re.findall(r"entered \d+ times", stats), flush=True)
            if mode != "off":
                assert re.search(r"entered [1-9]\d* times", stats)
            assert own.pop() == "result 0"
            assert len(otp) == len(own), (len(otp), len(own))
            for i, (a, b) in enumerate(zip(otp, own)):
                if a != b and release == "29" and known_badfun(i, a, b):
                    print(flags, mode, i, "known duplicate via1 frame on OTP")
                elif a != b:
                    print(flags, mode, i, "OTP", a, "Bloom", b)
                    wrong += 1
    if name == "hot_paths":
        reference = None
        for mode in ("off", "on", "check"):
            own, stats = run([vm, "-pa", work, *paths, "--otp", release, version, "--stats",
                              "--heap", "0", name, "collection"], BLOOM_JIT=mode, BLOOM_JIT_STATS="1")
            assert own == ["result 0"]
            if mode != "off":
                assert re.search(r"entered [1-9]\d* times", stats)
            counts = reductions(stats)
            print(mode, "forced collection", counts)
            if reference is None:
                reference = counts
            if counts[1] == 0 or counts != reference:
                wrong += 1
    print("differences", wrong)
    raise SystemExit(bool(wrong))
