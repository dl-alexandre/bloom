-module(observe).
-export([start/0]).
start() ->
    Parent = self(),
    {P,M} = spawn_monitor(fun() ->
        receive go -> ok end,
        Parent ! {back,handoff:cpu(Parent,foo)}
    end),
    1 = erlang:trace(P,true,[procs,'receive',send,{tracer,Parent}]),
    P ! go,
    receive entered -> ok after 4000 -> error(no_entry) end,
    [{status,running},{current_function,{handoff,cpu,2}}] = process_info(P,[status,current_function]),
    1 = handoff:release(),
    receive {back,{2,1,foo}} -> ok after 4000 -> error(no_return) end,
    receive {'DOWN',M,process,P,normal} -> ok end,
    receive {trace,P,'receive',go} -> ok after 2000 -> error(missed_receive) end,
    receive {trace,P,send,{back,{2,1,foo}},Parent} -> ok after 2000 -> error(missed_send) end,
    receive {trace,P,exit,normal} -> ok after 2000 -> error(missed_exit) end,
    io:format("trace ok~n"),
    Release=handoff:release_fun(),
    {Q,R} = spawn_monitor(fun() -> handoff:holding(Parent) end),
    receive entered -> ok after 4000 -> error(no_entry) end,
    true = code:delete(handoff),
    true = erlang:check_process_code(Q,handoff),
    false = code:soft_purge(handoff),
    1 = Release(),
    receive {'DOWN',R,process,Q,normal} -> io:format("purge ok~n") after 4000 -> error(no_exit) end.
