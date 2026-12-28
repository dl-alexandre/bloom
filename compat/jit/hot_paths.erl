%% I13. Compare each generated answer with OTP, including failing calls and their traces.
-module(hot_paths).
-export([start/0, target/2, collection/0]).
-compile({no_inline, [id/1, by_name/4, via_fun/3]}).

id(X) -> X.
target(A, B) -> {A, B}.
by_name(M, F, A, B) -> M:F(A, B).
via_fun(F, A, B) -> F(A, B).
report(F) ->
    erlang:display(try F() catch C:R:S -> {C, R, S} end).

start() ->
    Terms = [a, [], 1, 1.0, 1 bsl 90, <<11:5>>, <<1,2,3>>, binary:copy(<<5>>, 8192),
             {a,[b]}, [[[[[deep]]]]], [a,b|c], #{a => {a,42}}, {[],[{},[1]]}],
    [table(K, Terms) || K <- [set, bag, duplicate_bag, ordered_set]],
    [paths(N) || N <- lists:seq(0, 36)],
    [report(F) || F <- [
        fun() -> lists:keyfind(id(9007199254740993), 1, [{9007199254740992.0}]) end,
        fun() -> lists:keymember(id(z), 0, []) end,
        fun() -> lists:member(id(x), [a,b|c]) end,
        fun() -> lists:reverse(id([1|2]), 3) end,
        fun() -> binary_part(id(<<"abc">>), 2, 2) end,
        fun() -> binary:part(id(<<"abc">>), 2, -2) end,
        fun() -> maps:put(k, 1, id([])) end,
        fun() -> map_get(k, id(#{})) end,
        fun() -> via_fun(fun maps:get/2, x, #{}) end,
        fun() -> by_name(id(maps), get, x, #{}) end,
        fun() -> by_name(id(bad_module), missing, x, #{}) end,
        fun() -> by_name(id([]), bad, x, #{}) end]],
    erlang:display(loop(2000, id(?MODULE), id(target), [])),
    0.

table(Kind, Terms) ->
    T = ets:new(t, [Kind]),
    [ets:insert(T, {{N,X}, {X,[Y|X]}, Y, #{value => Y}})
     || {N,X} <- lists:enumerate(Terms), Y <- Terms],
    [begin
        Key = binary_to_term(term_to_binary({N,X})),
        erlang:display({Kind,N,length(ets:lookup(T,Key)),ets:member(T,{N,{X}})}),
        [begin
            Results = ets:select(T, [{P, [], ['$_']}]),
            erlang:display({Kind,N,length(Results),erlang:phash2(lists:sort(Results))})
         end || P <- [
            {Key,'_','_','_'},
            {{'_',X},{'$1',['$2'|'$1']},'$2','_'},
            {'_',{'$1',[X|'$1']},'_','_'},
            {'_','_',X,#{value => X}},
            {'_',{'$1',['$1'|'$1']},'$1','_'},
            {'_',{X,['$1'|X]},'$1',#{value => '$1'}},
            {'_',{'_',['_'|X]},X,'_'},
            {'_',{'_',[X|'_']},'$1',#{value => '$1'}}]]
     end || {N,X} <- lists:enumerate(Terms)],
    ets:delete(T).

paths(N) ->
    M = maps:from_list([{I, I*I} || I <- lists:seq(1, N)]),
    K = id(k),
    M1 = maps:put(K, N, M),
    M2 = M1#{a => N, z => N, k := N+1},
    B = <<N,1,2,3,4,5,6,7,8,9>>,
    L = [{<<0>>,0}, skip, {}, {B,N}, {N*1.0,last}],
    C = binary:copy(B),
    erlang:display({N, map_get(K,M1), maps:is_key(K,M2), maps:get(K,M2),
                    lists:sort(maps:to_list(M2)),is_map_key(id(b), M2),
                    lists:keyfind(C,1,L), lists:keymember(N,1,L), lists:member({C,N},L),
                    lists:reverse(L,tail), binary_part(B,N rem 5,5)}).

loop(0, _, _, A) -> erlang:phash2(A);
loop(N, M, F, A) ->
    X = M:F(N, N+1),
    case N rem 17 of 0 -> erlang:garbage_collect(); _ -> ok end,
    loop(N-1, M, F, [X|A]).

%% Forcing collection here gives both engines the same sequence of live data.
collection() -> pieces(5000).
pieces(0) -> 0;
pieces(N) ->
    {_,_} = split_binary(<<N:32,0:128>>, 1),
    pieces(N-1).
