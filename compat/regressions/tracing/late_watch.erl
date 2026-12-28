-module(late_watch).
-export([run/0]).
run() ->
    {D,R} = spawn_monitor(fun() -> receive stop -> ok end end),
    S = trace:session_create(my_session,D,[]),
    ok = trace:system(S,busy_dist_port,true),
    erlang:system_monitor(D,[busy_dist_port]),
    seq_trace:set_system_tracer(D),
    D ! stop,receive {'DOWN',R,_,_,_} -> ok end,
    timer:sleep(30),
    erlang:display({dead,erlang:system_monitor() =:= undefined,
        seq_trace:get_system_tracer() =:= false,
        try trace:info(S,system,all) catch error:badarg -> badarg end}),
    catch trace:session_destroy(S),
    seq_trace:set_system_tracer(false), ok.
