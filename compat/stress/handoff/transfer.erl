%% Leave a receive deadline in place when another process first goes dirty.
-module(transfer).
-export([start/0]).

counts() ->
    {R,_} = erlang:statistics(exact_reductions),
    {T,_} = erlang:statistics(context_switches),
    {C,_,_} = erlang:statistics(garbage_collection),
    {R,T,C}.

advance(0) -> ok;
advance(N) ->
    true = erlang:garbage_collect(),
    erlang:yield(),
    advance(N-1).

start() ->
    {module,handoff} = code:ensure_loaded(handoff),
    advance(120),
    {R,T,C} = counts(),
    P = spawn_link(fun() ->
        receive go -> 42 = handoff:noop(42) end,
        receive finish -> ok end
    end),
    A = erlang:monotonic_time(millisecond),
    P ! go,
    receive after 100 -> ok end,
    B = erlang:monotonic_time(millisecond),
    true = B - A >= 98 andalso B - A < 1000,
    {status,waiting} = process_info(P,status),
    P ! finish,
    %% A stale wake must not end the next wait early.
    receive after 30 -> ok end,
    true = erlang:monotonic_time(millisecond) - B >= 28,
    advance(10),
    {R1,T1,C1} = counts(),
    true = R1 > R andalso T1 > T andalso C1 > C,
    io:format("transfer ok~n").
