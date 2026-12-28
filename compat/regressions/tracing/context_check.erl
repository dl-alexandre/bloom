-module(context_check).
-export([run/0]).
run() ->
    process_flag(trap_exit,true),
    Me = self(),
    P = spawn_link(fun() -> seq_trace:set_token(label,42), exit(marker) end),
    receive {'EXIT',P,marker} -> report(link_exit) end,
    seq_trace:set_token([]),
    Q = spawn(fun() -> seq_trace:set_token(label,42), exit(Me,marker) end),
    receive {'EXIT',Q,marker} -> report(explicit_exit) end,
    seq_trace:set_token([]),
    A = alias([priority]),
    [begin seq_trace:set_token(label,I), self() ! {normal,I} end || I <- lists:seq(1,80)],
    seq_trace:set_token(label,42), erlang:send(A,urgent,[priority]),
    receive urgent -> report(priority) end,
    OK = [begin receive {normal,I} -> seq_trace:get_token(label) =:= {label,I} end end
           || I <- lists:seq(80,1,-1)],
    erlang:display({selective,lists:all(fun(X)->X end,OK)}),
    seq_trace:set_token([]),
    Port = open_port({spawn,"cat"},[binary]),
    S = spawn(fun() -> receive go -> Me ! {Port,fake} end end),
    S ! go, seq_trace:set_token(label,42),
    receive {Port,fake} -> report(lookalike) end,
    port_close(Port),seq_trace:set_token([]),
    seq_trace:set_token(label,42),
    C = spawn_opt(fun() -> report(child), Me ! ready end,[{max_heap_size,2000}]),
    receive ready -> report(parent) end, true = is_pid(C), seq_trace:set_token([]),ok.
report(Tag) -> erlang:display({Tag,seq_trace:get_token(label) =:= {label,42}}).
