%% I1, I3, I9. With one ordinary scheduler a worker can still change a
%% table: it ends a process that owns the table and has it fixed. Compiled
%% reads of other rows have to take the same lock as that.
-module(rows).
-export([start/0]).

start() ->
    {module, handoff} = code:ensure_loaded(handoff),
    %% From here on the runtime is shared.
    1 = handoff:noop(1),
    1 = erlang:system_info(schedulers),
    T = ets:new(rows, [set, public, {heir, self(), back}]),
    true = ets:insert(T, [{K, K * 3} || K <- lists:seq(1, 64)]),
    {Reader, M} = spawn_monitor(fun() -> read(T, 0) end),
    [round(T, I) || I <- lists:seq(1, 300)],
    Reader ! {stop, self()},
    receive {read, N} when N > 0 -> ok end,
    receive {'DOWN', M, process, Reader, normal} -> ok end,
    io:format("rows ok~n").

%% The one that ends removes the rows that stayed while it had the table fixed,
%% and gives the table back. The only worker for such calls is held by another
%% process, so the one that is killed waits for it and ends there.
round(T, I) ->
    Extra = lists:seq(1000, 1127),
    true = ets:insert(T, [{K, I} || K <- Extra]),
    Self = self(),
    {P, M} = spawn_monitor(fun() ->
        receive {'ETS-TRANSFER', T, Self, go} -> ok end,
        true = ets:safe_fixtable(T, true),
        Self ! fixed,
        receive call -> Self ! calling end,
        handoff:noop(1),
        error(still_here)
    end),
    true = ets:give_away(T, P, go),
    receive fixed -> ok end,
    [true = ets:delete(T, K) || K <- Extra],
    {Holder, N} = spawn_monitor(fun() -> handoff:cpu(Self, held) end),
    receive entered -> ok end,
    P ! call,
    receive calling -> ok end,
    receive after 2 -> ok end,
    exit(P, kill),
    1 = handoff:release(),
    receive {'DOWN', M, process, P, killed} -> ok end,
    receive {'ETS-TRANSFER', T, P, back} -> ok end,
    receive {'DOWN', N, process, Holder, normal} -> ok end,
    64 = ets:info(T, size),
    ok.

read(T, N) ->
    receive {stop, From} -> From ! {read, N}
    after 0 -> each(T, 64), read(T, N + 1)
    end.

each(_, 0) -> ok;
each(T, K) ->
    true = ets:member(T, K),
    [{K, V}] = ets:lookup(T, K),
    V = ets:lookup_element(T, K, 2),
    V = K * 3,
    each(T, K - 1).
