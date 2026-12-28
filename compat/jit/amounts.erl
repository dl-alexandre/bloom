%% I13. Generate answers at integer, flat map and iterator page boundaries.
-module(amounts).
-export([start/0]).
-compile({no_inline, [show/1, order/2, read/1, add/2]}).

show(X) -> integer_to_binary(X).
order(X,Y) -> {X < Y, Y < X, X >= Y, Y >= X, min(X,Y), max(X,Y)}.
read(K) -> get(K).
add(K,M) -> M#{K => {K}}.

answer(F) ->
    erlang:display(try F() catch C:R:S -> {C,R,S} end).

start() ->
    digits(1, 20),
    [answer(fun() -> show(X) end) ||
        X <- [0, (1 bsl 59)-1, 1 bsl 59, -(1 bsl 59), -(1 bsl 59)-1,
              1 bsl 4096, -1, 1.0, bad, [], <<>>]],
    [erlang:display(order(X,Y)) ||
        X <- [-1, 0, 1, -(1 bsl 59), (1 bsl 59)-1, 1.0, atom, <<>>],
        Y <- [(1 bsl 59), -(1 bsl 59)-1, 1 bsl 1024, -(1 bsl 1024)]],
    [dictionary(K) || K <- [price, other, {key,1}, 17]],
    [maps_of(N) || N <- [0,1,10,31,32,33,63,64,65,257,2000]],
    [answer(fun() -> maps:from_list(L) end) ||
        L <- [[{1,a},{2,b},{1,c}], [{1,a},{1.0,b}], [{1,a}|bad], [{1,a},bad]]],
    [erlang:display(maps:to_list(lists:foldl(fun add/2, #{}, L))) ||
        L <- [[1,-2,3,0,-4,1], [2,1.0,1,-1], [a,3,1], [1 bsl 65,4,3]]],
    children(),
    0.

digits(_, 0) -> ok;
digits(N, Left) ->
    erlang:display([show(X) || X <- [N-1,N,N+1]]),
    digits(N*10, Left-1).

dictionary(K) ->
    undefined = read(K),
    undefined = read(K),
    undefined = put(K, {value,K}),
    erlang:garbage_collect(),
    {value,K} = read(K),
    {value,K} = erase(K),
    undefined = read(K),
    Parent = self(),
    Child = spawn(fun() ->
        put(K, present),
        Parent ! ready,
        receive go -> Parent ! {answer,read(K)} end
    end),
    receive ready -> undefined = read(K), Child ! go end,
    receive {answer,A} -> erlang:display({K,read(K),A}) end.

maps_of(N) ->
    Keys = lists:seq(1,N),
    Pairs = [{K,K+1} || K <- Keys],
    M = maps:from_list(Pairs),
    M = maps:from_list(lists:reverse(Pairs)),
    Fold = maps:fold(fun(K,V,A) -> [{K,V}|A] end, [], M),
    erlang:display({N,erlang:phash2(maps:to_list(M)),erlang:phash2(Fold)}).

children() ->
    process_flag(trap_exit, true),
    Pids = [spawn_link(fun() -> receive finish -> exit(done) end end) ||
            _ <- lists:seq(1,80)],
    [begin
        P ! finish,
        receive {'EXIT',P,done} -> ok end
    end || P <- Pids],
    erlang:display(length(Pids)).
