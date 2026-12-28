-module(stale_tracer).
-export([run/0]).
run() ->
    {D,R} = spawn_monitor(fun() -> receive stop -> ok end end),
    false = seq_trace:set_system_tracer(D),
    D ! stop, receive {'DOWN',R,process,D,normal} -> ok end,
    timer:sleep(100),
    erlang:display({stale_tracer,seq_trace:get_system_tracer() =:= D,
                    seq_trace:set_system_tracer(false) =:= D}).
