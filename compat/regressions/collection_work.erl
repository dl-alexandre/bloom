%% Run with the default budget. Keep the result alive until after reading
%% the counter. A major collection of 4096 cons cells moves 8192 words.
-module(collection_work).
-export([run/0, copies/0]).

run() ->
    ok = copies(),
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

%% A copied list can end in a literal or continue through a different
%% object. Raw payload words must never be mistaken for local pointers.
copies() ->
    T = ets:new(rows, [set,public]),
    B = binary:copy(<<3,0,0,0,0,0,0,0>>, 128),
    Ref = make_ref(),
    L = lists:seq(-2048, 2047),
    Terms = [L, L ++ [a,b,c], L ++ {B,Ref}, [L,B,Ref | L],
             {1,3,L,1.0,1 bsl 100,#{k => L}}, [L | <<5:3>>]],
    [begin
         true = ets:insert(T, {key,Value}),
         [{key,Value}] = ets:lookup(T, key)
     end || Value <- Terms],
    true = ets:delete(T),
    ok.
