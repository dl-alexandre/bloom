%% Run with one scheduler. Compare the median switch count and elapsed
%% microseconds for a one-millisecond timer next to a runnable worker.
%% Bound the median switch count, leaving wall time free on a busy machine.
-module(timer_turns).
-export([run/0]).

run() ->
    1 = erlang:system_info(schedulers_online),
    A = lists:seq(1, 1024),
    B = lists:seq(1, 1023) ++ [1025],
    Worker = spawn(fun() -> compute(A, B) end),
    try
        _ = sample(),
        Values = [sample() || _ <- lists:seq(1, 51)],
        true = is_process_alive(Worker),
        Switches = median([N || {N, _} <- Values]),
        io:format("switches ~B gap_us ~B~n",
            [Switches, median([T || {_, T} <- Values])]),
        true = Switches =< 3,
        ok
    after
        exit(Worker, kill)
    end.

compute(A, B) when A < B -> compute(A, B).

sample() ->
    {N, _} = statistics(context_switches),
    Start = erlang:monotonic_time(microsecond),
    erlang:send_after(1, self(), tick),
    receive tick -> ok end,
    Stop = erlang:monotonic_time(microsecond),
    {M, _} = statistics(context_switches),
    {M - N, Stop - Start}.

median(X) -> lists:nth(26, lists:sort(X)).
