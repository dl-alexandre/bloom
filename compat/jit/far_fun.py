#!/usr/bin/env python3
"""I13. A call_fun2 whose only live X registers are the argument and the fun.

VM=path python3 compat/jit/far_fun.py
"""
import os, re, subprocess, tempfile

# Pass the fun along and clear each source. This also makes the stretch long
# enough for the ordinary JIT entry policy, even without eager compilation.
MOVES = "".join(f"  {{move,{{x,{i}}},{{x,{i+1}}}}}.\n  {{move,nil,{{x,{i}}}}}.\n" for i in range(1, 9))
ASM = """{module, far_fun}.
{exports, [{call,2},{tail,2}]}.
{attributes, []}.
{labels, 5}.
{function, call, 2, 2}.
  {label,1}.
  {func_info,{atom,far_fun},{atom,call},2}.
  {label,2}.
  {allocate,0,2}.
MOVES
  {call_fun2,{atom,safe},1,{x,9}}.
  {test_heap,3,1}.
  {put_tuple2,{x,0},{list,[{atom,answer},{x,0}]}}.
  {deallocate,0}.
  return.
{function, tail, 2, 4}.
  {label,3}.
  {func_info,{atom,far_fun},{atom,tail},2}.
  {label,4}.
  {allocate,0,2}.
MOVES
  {call_fun2,{atom,safe},1,{x,9}}.
  {deallocate,0}.
  return.
"""
MAKER = """-module(far_make).
-export([make/1]).
make(N) -> fun(X) -> X + N end.
"""
DRIVER = """-module(far_run).
-export([call/0,tail/0,decoded/0,last/0]).
call() -> far_fun:call(19, far_make:make(23)).
tail() -> far_fun:tail(19, far_make:make(23)).
decoded() -> far_fun:call(19, binary_to_term(BYTES)).
last() -> far_fun:tail(19, binary_to_term(BYTES)).
"""

def main():
    vm = os.path.abspath(os.environ["VM"])
    bad = entered = 0
    with tempfile.TemporaryDirectory() as work:
        def stock(code):
            return subprocess.check_output(["erl", "-noshell", "-eval", code + ", halt()."], cwd=work).splitlines()[-1]
        def compile_file(name, source):
            with open(os.path.join(work, name), "w") as f:
                f.write(source)
            subprocess.run(["erlc", "+deterministic", name], cwd=work, check=True)
        compile_file("far_fun.S", ASM.replace("MOVES", MOVES))
        compile_file("far_make.erl", MAKER)
        # A new VM has not yet loaded far_make when the decoded fun calls it.
        data = stock('io:format("~w~n",[term_to_binary(far_make:make(23))])')
        compile_file("far_run.erl", DRIVER.replace("BYTES", data.decode()))
        for name in ("call", "tail", "decoded", "last"):
            expected = stock(f"erlang:display(far_run:{name}())")
            print(name, "OTP", expected.decode())
            for mode, flags in [("off", ["--plain"]), ("off", []), ("on", []), ("check", [])]:
                for limits in ([], ["--budget", "1"], ["--heap", "0"], ["--budget", "1", "--heap", "0"]):
                    p = subprocess.run([vm, "-pa", work, *flags, *limits, "far_run", name], cwd=work,
                                       env=dict(os.environ, BLOOM_JIT=mode, BLOOM_JIT_STATS="1"),
                                       capture_output=True, timeout=15)
                    count = re.search(rb"entered (\d+) times", p.stderr)
                    if count and int(count[1]):
                        entered += 1
                    # With a single reduction the caller may already have spent it.
                    jit = mode == "off" or (b", 0 refused" in p.stderr and count and
                                             ("--budget" in limits or int(count[1]) > 0))
                    if p.returncode or p.stdout.strip() != b"result " + expected or not jit:
                        print(name, mode, flags + limits, p.returncode, p.stdout[:200], p.stderr[:350])
                        bad += 1
    print(f"{64 - bad}/64 matched, {entered} runs entered machine code")
    raise SystemExit(bool(bad))

if __name__ == "__main__":
    main()
