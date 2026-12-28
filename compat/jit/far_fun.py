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
-export([call/0,tail/0,decoded/0,last/0,moved_call/0,moved_tail/0]).
call() -> far_fun:call(19, far_make:make(23)).
tail() -> far_fun:tail(19, far_make:make(23)).
decoded() -> far_fun:call(19, binary_to_term(BYTES)).
last() -> far_fun:tail(19, binary_to_term(BYTES)).
moved_call() -> moved(fun far_fun:call/2).
moved_tail() -> moved(fun far_fun:tail/2).
%% The module of the decoded fun is not there, so the process waits at call_fun2 and goes on where it was last told to:
%% on another scheduler, whose far registers still hold what another process has left there.
moved(Call) ->
    {answer, 0} = far_fun:call(0, fun(X) -> X end),
    {P, M} = spawn_opt(fun() -> true = dirt({a}, {b}, {c}, {d}, {e}, {f}, {g}, {h}, {i}, {j}) end,
                       [monitor, {scheduler, 2}]),
    receive {'DOWN', M, process, P, normal} -> ok end,
    Fun = binary_to_term(BYTES),
    process_flag(scheduler, 1),
    erlang:yield(),
    Before = erlang:system_info(scheduler_id),
    process_flag(scheduler, 2),
    Answer = Call(19, Fun),
    {Before, Answer, erlang:system_info(scheduler_id)}.
dirt(_, _, _, _, _, _, _, _, _, _) -> true.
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
        # `spawn_opt/2` is OTP's own code.
        erts = stock("io:format(\"~n~s~n\", [code:lib_dir(erts)])").decode() + "/ebin"
        names = ("call", "tail", "decoded", "last", "moved_call", "moved_tail")
        for name in names:
            expected = stock(f"erlang:display(far_run:{name}())")
            print(name, "OTP", expected.decode())
            for mode, flags in [("off", ["--plain"]), ("off", []), ("on", []), ("check", [])]:
                for limits in ([], ["--budget", "1"], ["--heap", "0"], ["--budget", "1", "--heap", "0"]):
                    p = subprocess.run([vm, "--schedulers", "4", "-pa", work, "-pa", erts, *flags, *limits, "far_run", name], cwd=work,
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
    total = len(names) * 16
    print(f"{total - bad}/{total} matched, {entered} runs entered machine code")
    raise SystemExit(bool(bad))

if __name__ == "__main__":
    main()
