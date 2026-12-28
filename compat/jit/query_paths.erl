%% I13. Common operations on the way to a port, including their exits.
-module(query_paths).
-export([start/0]).
-compile({no_inline, [size_of/1, split/2, name/2, bytes/2, change/3]}).

size_of(X) -> iolist_size(X).
split(B, At) -> split_binary(B, At).
name(B, Encoding) -> binary_to_atom(B, Encoding).
bytes(A, Encoding) -> atom_to_binary(A, Encoding).
change(T, K, C) -> ets:update_element(T, K, C).

answer(F) ->
    erlang:display(try F() catch C:R:S -> {C,R,S} end).

start() ->
    [check(N) || N <- lists:seq(0, 127)],
    [answer(fun() -> size_of(X) end) ||
        X <- [0, 257, [256], [-1], [1|2], [[]|not_a_list], [<<1:3>>],
              [[], <<>>, 0, 255 | <<1>>], [[2|3]], [1.0], [a], {x}, <<>>]],
    [answer(fun() -> name(X, utf8) end) ||
        X <- [<<255>>, <<0:1>>, not_binary, 1, binary:copy(<<97>>, 256)]],
    [answer(fun() -> bytes(X, utf8) end) || X <- [1, [], {}, <<>>]],
    [answer(fun() -> split(<<1,2,3:2>>, At) end) ||
        At <- [-1,0,1,2,3,1 bsl 120, not_number]],
    [row(K) || K <- [set, ordered_set]],
    receive_refs(50, []),
    0.

check(N) ->
    B = binary:copy(<<N>>, N),
    L = [N, [], B, [<<1>>, [B]], [N|B] | B],
    A = <<(binary:copy(<<97>>, N))/binary, 120>>,
    D = <<(binary:copy(<<98>>, N))/binary, 120>>,
    Names = [begin
        T = name(X, utf8),
        {bytes(T, utf8) =:= X, bytes(T, unicode) =:= X, name(X, utf8) =:= T}
    end || X <- [A, A, D, D, A]],
    <<_:1, Unaligned:N/binary>> = <<0:1, B/binary>>,
    {Left, Right} = split(Unaligned, N div 2),
    erlang:display({N, Names, size_of(L), size_of([B, N|B]),
                    list_to_bitstring([L, <<3:2>>]) =:= <<(iolist_to_binary(L))/binary, 3:2>>,
                    <<Left/binary,Right/binary>> =:= B}).

row(Kind) ->
    T = ets:new(rows, [Kind]),
    Key = case Kind of ordered_set -> 1.0; set -> 1 end,
    Bytes = binary:copy(<<7>>, 1024),
    true = ets:insert(T, {1, {old, Bytes}, [self(),Bytes]}),
    true = change(T, Key, {2, [Bytes, changed]}),
    [{Stored, [Bytes, changed], [Pid, Bytes]}] = ets:lookup(T, Key),
    try change(T, Key, [{2,a},{0,b}]) catch error:badarg -> erlang:display(badarg) end,
    [{Stored, [Bytes, changed], _}] = ets:lookup(T, Key),
    erlang:display({Stored, Pid =:= self()}),
    ets:delete(T).

receive_refs(0, Seen) ->
    erlang:display(length(lists:usort(Seen)));
receive_refs(N, Seen) ->
    R = make_ref(),
    self() ! {R,N},
    receive {R,N} -> receive_refs(N-1, [R|Seen]) end.
