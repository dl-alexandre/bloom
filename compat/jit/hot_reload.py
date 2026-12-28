#!/usr/bin/env python3
"""I13. Keep a dynamic call site across 30 replacements. Trace a newly inlined BIF."""
import os
import reload

reload.DRIVER = reload.DRIVER.replace("say(loaded,", """say(named, named(id(renewed), id(version), 200)),
    case N of 2 -> trace_calls(); _ -> ok end,
    say(loaded,""") + """
id(X) -> X.
named(_, _, 0) -> 0;
named(M, F, N) -> M:F() + named(M, F, N-1).

trace_calls() ->
    Parent = self(),
    P = spawn(fun() ->
        receive go -> Parent ! {found, find(64, id([{k,1}]))} end
    end),
    MFA = {lists, keyfind, 3},
    erlang:trace_pattern(MFA, true, []),
    erlang:trace(P, true, [call]),
    P ! go,
    receive {found, Result} -> say(found, Result) end,
    Ref = erlang:trace_delivered(P),
    receive {trace_delivered, P, Ref} -> ok after 5000 -> say(delivery, late) end,
    erlang:trace_pattern(MFA, false, []),
    say(calls, count(P, 0)),
    say(untraced, find(64, [{k,1}])).
find(0, _) -> 0;
find(N, L) ->
    {k, I} = lists:keyfind(k, 1, L),
    I + find(N-1, L).
count(P, N) ->
    receive {trace, P, call, {lists,keyfind,_}} -> count(P, N+1) after 0 -> N end.
"""
os.environ["ERL_COMPILER_OPTIONS"] = "deterministic"
reload.main()
