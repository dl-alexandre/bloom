%% The first spawned process starts with no arguments and no heap words.
%% Nothing in its call loop allocates or receives. A peer on its own
%% scheduler must still run, and a different scheduler must reach it.
-module(loan_turns).
-export([start/0, spin/0, observe/2]).

spin() -> spin().

start() ->
    N = erlang:system_info(schedulers_online),
    true = N >= 2,
    {P, M} = spawn_opt(?MODULE, spin, [], [monitor, {scheduler, N}]),
    {Q, R} = spawn_opt(?MODULE, observe, [P, N], [monitor, {scheduler, 1}]),
    receive {'DOWN', R, process, Q, normal} -> ok after 10000 -> error(observer) end,
    receive {'DOWN', M, process, P, killed} -> ok after 10000 -> error(stop) end,
    ok.

observe(P, N) ->
    1 = erlang:system_info(scheduler_id),
    {reductions, Before} = process_info(P, reductions),
    Self = self(),
    spawn_opt(fun() -> Self ! {turn, erlang:system_info(scheduler_id)} end, [{scheduler, N}]),
    receive {turn, N} -> ok after 5000 -> error(starved) end,
    {reductions, After} = process_info(P, reductions),
    true = After > Before,
    true = erlang:garbage_collect(P),
    true = exit(P, kill),
    ok.
