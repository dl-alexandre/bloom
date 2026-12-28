#!/usr/bin/env python3
"""I13. Check badarith arguments with the operand order and destinations fixed."""
import os
from pathlib import Path
import re
import subprocess
import tempfile


def cases():
    x, y, z = "{x,0}", "{x,1}", "{y,0}"
    for op in ("+", "-", "*", "div", "rem", "band", "bor", "bxor"):
        for bad in (x, z):
            for other in (y, "{y,1}", "{integer,-6}", "{integer,0}", "{literal,11529215046068469760}", "{atom,bad}"):
                for a, b in ((bad, other), (other, bad)):
                    yield [bif(op, a, b, x)]
        for dest in (y, "{y,1}"):
            for other in (x, z, "{atom,bad}"):
                for a, b in ((other, dest), (dest, other)):
                    for out in (dest, "{x,3}"):
                        yield [bif("*", y, "{integer,-6}", dest), bif(op, a, b, out)]
    for mul in ("gc_bif", "bif"):
        for add in ("gc_bif", "bif"):
            for gap in ([], ['{line,[{location,"products.erl",7}]}.'], ["{move,{integer,7},{x,3}}."]):
                for a, b in ((y, "{x,2}"), ("{integer,-6}", y), ("{y,1}", y)):
                    yield [bif("*", a, b, y, mul), *gap, bif("+", x, y, y, add)]


def bif(op, a, b, dest, kind="gc_bif"):
    live = "4," if kind == "gc_bif" else ""
    return f"{{{kind},'{op}',{{f,0}},{live}[{a},{b}],{dest}}}."


def generate(work, tests):
    names = [f"f{i}" for i in range(len(tests))]
    exports = ",".join("{" + name + ",4}" for name in names)
    code = ["{module,products}.", "{exports,[" + exports + "]}.", "{attributes,[]}.",
            "{labels,%d}." % (2 * len(names) + 1)]
    for i, body in enumerate(tests):
        code += ["{function,%s,4,%d}." % (names[i], 2*i+2), "{label,%d}." % (2*i+1),
                 "{func_info,{atom,products},{atom,%s},4}." % names[i], "{label,%d}." % (2*i+2),
                 "{allocate,2,4}.", "{move,{x,0},{y,0}}.", "{move,{x,2},{y,1}}.",
                 *body, "{deallocate,2}.", "return."]
    (work / "products.S").write_text("\n".join(code) + "\n")
    calls = ",\n".join(f"fun() -> products:{name}(wrong,7,-6,0) end" for name in names)
    (work / "products_run.erl").write_text("""-module(products_run).
-export([start/0]).
test([]) -> 0;
test([F|T]) ->
    try F() of X -> erlang:display({value,X})
    catch error:badarith:S ->
        [{erlang,Op,Args,_}|_] = S,
        erlang:display({Op,Args})
    end,
    test(T).
start() -> test([""" + calls + "]).\n")


def run(work, args, **env):
    p = subprocess.run(args, cwd=work, env={**os.environ, **env}, capture_output=True, check=True)
    return p.stdout.splitlines(), p.stderr


with tempfile.TemporaryDirectory() as directory:
    work = Path(directory)
    tests = list(cases())
    generate(work, tests)
    run(work, ["erlc", "+deterministic", "products.S", "products_run.erl"])
    info = 'io:format("~s ~s~n",[erlang:system_info(otp_release),erlang:system_info(version)]),'
    lines, _ = run(work, ["erl", "-noshell", "-eval", info + "products_run:start(),halt()."])
    version = lines.pop(0).decode().split()
    assert len(lines) == len(tests)
    spent = None
    for mode in ("off", "on", "check"):
        cmd = [os.path.abspath(os.environ["VM"]), "-pa", directory, "--otp", *version, "--stats", "products_run"]
        actual, stats = run(work, cmd, BLOOM_JIT=mode, BLOOM_JIT_STATS="1")
        assert actual.pop() == b"result 0" and len(actual) == len(lines)
        reductions = int(re.search(rb"(\d+) reductions", stats)[1])
        assert spent is None or reductions == spent
        spent = reductions
        if mode != "off":
            assert re.search(rb"entered [1-9]\d* times", stats)
        wrong = [(test, x, y) for test, x, y in zip(tests, lines, actual) if x != y]
        print(mode, len(lines), reductions, len(wrong), "differences")
        assert not wrong, wrong[:2]
