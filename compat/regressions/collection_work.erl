%% Run with the default budget. Keep the result alive until after reading
%% the counter. A major collection of 4096 cons cells moves 8192 words.
-module(collection_work).
-export([run/0]).

run() ->
    Empty = collect(0),
    Live = collect(4096),
    Small = reads(233),
    Room = reads(5000000),
    io:format("empty ~B live ~B short_heap ~B large_heap ~B~n",
              [Empty, Live, Small, Room]),
    true = abs((Live - Empty) - 819) =< 8,
    true = Small > Room + 4096,
    true = Room < 2048,
    ok.

collect(N) ->
    child(200000, fun() ->
        L = lists:seq(1, N),
        erlang:yield(),
        {reductions, A} = process_info(self(), reductions),
        true = erlang:garbage_collect(),
        {reductions, B} = process_info(self(), reductions),
        N = length(L),
        B - A
    end).

reads(H) ->
    child(H, fun() ->
        T = ets:new(rows, [set]),
        true = ets:insert(T, {key, lists:seq(1, 2048)}),
        true = erlang:garbage_collect(),
        erlang:yield(),
        {reductions, A} = process_info(self(), reductions),
        1 = look(T, 512, 0),
        {reductions, B} = process_info(self(), reductions),
        B - A
    end).

look(_, 0, X) -> X;
look(T, N, _) ->
    [{key, [X | _]}] = ets:lookup(T, key),
    look(T, N - 1, X).

child(H, F) ->
    Parent = self(),
    Pid = spawn_opt(fun() -> Parent ! {self(), F()} end,
                    [link, {min_heap_size, H}]),
    receive {Pid, R} -> R end.
