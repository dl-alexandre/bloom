%% Exercises the same call sites with immediate, literal and collected values.
-module(edge).
-export([start/0]).
-compile({no_inline,[id/1,merge/2,grow/3]}).
id(X) -> X.
merge(A,B) -> maps:merge(A,B).
grow(0,B,_) -> B;
grow(N,B,X) ->
    C = <<B/binary, N:16, X/binary>>,
    case N rem 19 of 0 -> erlang:garbage_collect(); _ -> ok end,
    grow(N-1,C,X).
test(F) ->
    try F() of V -> V catch C:R -> {C,R} end.
types(X) ->
    {is_atom(X),is_binary(X),is_bitstring(X),is_boolean(X),is_float(X),
     is_function(X),is_integer(X),is_list(X),is_map(X),is_number(X),
     is_pid(X),is_port(X),is_reference(X),is_tuple(X)}.
fields(#{<<"number">> := N, <<"name">> := X, tag := T}) -> {N,X,T};
fields(M) -> {missing,map_size(M)}.
start() ->
    M = #{<<"number">> => 3, <<"name">> => a, tag => b},
    <<_:3,K:4/binary,_:5>> = id(<<1:3,"name",0:5>>),
    [erlang:display(fields(X)) || X <- [M, maps:remove(tag,M), maps:remove(<<"name">>,M),
        maps:remove(<<"number">>,M), #{binary:copy(<<"number">>) => 5,K => c,tag => d},
        maps:merge(M,maps:from_list([{I,I} || I <- lists:seq(1,40)]))]],
    <<_:3,Bytes:16/bits,Tail/bits>> = id(<<1,2,3,4>>),
    [erlang:display(types(X)) || X <- [a,true,false,[],[a|b],0,1 bsl 99,-(1 bsl 99),
                                      -0.0,Bytes,Tail,<<>>,self(),make_ref(),list_to_port("#Port<0.4>"),
                                      fun types/1,fun erlang:is_binary/1,#{a=>1},{a,b}]],
    T = ets:new(walk, [ordered_set]),
    ets:insert(T, {1, a}),
    ets:insert(T, {1.0, b}),
    erlang:display({ets:first(T), ets:last(T), ets:next(T, 0), ets:prev(T, 2), ets:lookup(T, 1)}),
    ets:delete(T),
    [begin
        A = id(list_to_atom(lists:duplicate(N, $x))),
        B = atom_to_binary(A,utf8),
        <<_:3, Part:N/binary, _:5>> = <<5:3,B/binary,0:5>>,
        Large = binary:copy(<<N>>,512),
        View = binary:part(Large,13,N),
        Small = #{N => B}, Tree = maps:from_list([{I,I} || I <- lists:seq(1,45)]),
        Cases = [merge(L,R) || L <- [#{}, Small, Tree], R <- [#{}, Small, Tree]],
        erlang:display({N,erlang:phash2(Cases),binary_to_atom(Part,utf8),
                        binary_to_atom(B,utf8),atom_to_binary(A,utf8),
                        erlang:phash2(grow(74,<<>>,B)),erlang:phash2(grow(13,View,B))})
    end || N <- lists:seq(0,100)],
    [erlang:display(test(F)) || F <- [
        fun() -> merge(#{}, []) end,
        fun() -> merge(0, #{}) end,
        fun() -> binary_to_atom(id(<<255>>),utf8) end,
        fun() -> binary_to_atom(id(<<1:1>>),utf8) end,
        fun() -> binary_to_atom(id(<<195,172>>),unicode) end,
        fun() -> atom_to_binary(id(0),utf8) end,
        fun() -> erlang:module_loaded(id(0)) end,
        fun() -> erlang:module_loaded(id(?MODULE)) end,
        fun() -> erlang:module_loaded(id(no_such_module_for_test)) end]],
    [begin
        ok = persistent_term:put(K,N),
        N = persistent_term:get(K,none),
        ok = persistent_term:put(K,{N}),
        {N} = persistent_term:get(K),
        true = persistent_term:erase(K),
        erlang:display(persistent_term:get(K,empty))
    end || N <- lists:seq(1,20), K <- [edge_key,{edge_key,N}]],
    0.
