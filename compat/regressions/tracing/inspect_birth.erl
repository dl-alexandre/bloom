-module(inspect_birth).
-export([run/0, child/0]).
child() -> receive stop -> ok end.
run() ->
    process_flag(scheduler,1),
    process_flag(priority,max),
    P = spawn_opt(fun child/0,[{scheduler,1},{priority,low}]),
    erlang:suspend_process(P),
    [{_,I},{_,C0},{_,S}] = process_info(P,[initial_call,current_function,current_stacktrace]),
    erlang:display({before,I,C0,[{Mod,Fn,Ar} || {Mod,Fn,Ar,_} <- S]}),
    Ref = monitor(process,P), erlang:resume_process(P), P ! stop,
    receive {'DOWN',Ref,process,P,_} -> ok end,
    process_flag(priority,normal),
    [traced(What,When) || What <- [call_count,call_time,meta], When <- [before,after_birth]],
    {C,R} = spawn_monitor(fun() -> error(instant) end),
    receive {'DOWN',R,process,C,{instant,[{M,F,A,_}|_]}} -> erlang:display({failed,M,F,A}) end.
traced(What,When) ->
    Mfa = {?MODULE,child,0},
    Set = fun() -> 1 = erlang:trace_pattern(Mfa,true,[What]) end,
    When =:= before andalso Set(),
    process_flag(priority,max),
    P = spawn_opt(fun child/0,[{scheduler,1},{priority,low}]),
    true = erlang:suspend_process(P),
    When =:= after_birth andalso Set(),
    R = monitor(process,P),
    What =:= call_time andalso erlang:trace(P,true,[call]),
    P ! stop, erlang:resume_process(P), process_flag(priority,normal),
    receive {'DOWN',R,process,P,_} -> ok end,
    Seen = case What of
        meta -> receive {trace_ts,P,call,_,_} -> yes after 100 -> no end;
        call_time -> case erlang:trace_info(Mfa,What) of {_,[{_,N,_,_}]} -> N; {_,[]} -> empty; _ -> other end;
        _ -> element(2,erlang:trace_info(Mfa,What))
    end,
    erlang:display({What,When,Seen}),
    erlang:trace_pattern(Mfa,false,[What]).
