%% Compare the same pairs in both systems. Each line records the actual answers,
%% identifying sorted elements by their inputs so local pids and refs need no encoding.
-module(tm_pairs).
-export([start/0, reductions/0]).

start() ->
    init(),
    From = list_to_integer(os:getenv("FROM", "1")),
    Count = list_to_integer(os:getenv("COUNT", "200000")),
    loop(From, From + Count).

init() ->
    put(keys, list_to_tuple([list_to_atom("reverse_" ++ integer_to_list(100 + I))
                             || I <- lists:seq(48, 1, -1)])),
    put(ref, make_ref()),
    put(port, list_to_port("#Port<0.1>")).

loop(I, I) -> ok;
loop(I, End) ->
    Seed = (I * 1664525 + 1013904223) band 16#ffffffff,
    R = Seed bxor (Seed bsr 16),
    {A, B} = pair(I, R),
    L = [B, A, B],
    erlang:display({I, A == B, A /= B, A =:= B, A =/= B, A < B, A =< B,
                    max(A,B) =:= A, min(A,B) =:= A,
                    positions(lists:sort(L), A), positions(lists:usort(L), A),
                    [V || {_,V} <- lists:keysort(1, [{B,1},{A,2},{B,3}])],
                    positions(ordsets:from_list(L), A), ordsets:is_element(A, [B]),
                    lists:member(A, [B]), lists:keyfind(A, 1, [{B,ok}]) =/= false,
                    [A] -- [B] =:= []}),
    loop(I + 1, End).

positions(L, A) -> [X =:= A || X <- L].

rev_atom(I) -> element(1 + (I rem 48), get(keys)).
key(I, R) ->
    case I rem 17 of
        0 -> I;
        1 -> float(I);
        2 -> rev_atom(I);
        3 -> {I, rev_atom(I)};
        4 -> [I | rev_atom(I)];
        5 -> #{I => #{rev_atom(I) => R}};
        6 -> <<I:16, R:32, 1:1>>;
        7 -> <<I:16, R:32>>;
        8 -> 1 bsl (70 + I);
        9 when I == 9 -> self();
        10 when I == 10 -> get(ref);
        11 when I == 11 -> get(port);
        12 when I == 12 -> fun erlang:abs/1;
        13 when I == 13 -> fun() -> R end;
        9 -> {I, self()};
        10 -> {I, get(ref)};
        11 -> {I, get(port)};
        12 -> {I, fun erlang:abs/1};
        13 -> {I, fun() -> R end};
        14 -> [I];
        15 -> -(I+1);
        16 -> #{[I] => R}
    end.

%% Repeated runs at the flat/tree boundary. Most pairs share every
%% entry up to a single edit, often the last key in term order.
pair(I, R) ->
    N = case I rem 9 of
        0 -> 31; 1 -> 32; 2 -> 33; 3 -> 34; _ -> (R bsr 9) rem 41
    end,
    case I rem 20 of
        0 -> binaries(R rem 301, R);
        1 -> binaries(256 + R rem 45, R);
        2 -> {key(R rem 40,R), key((R bsr 8) rem 40,R)};
        3 -> {#{1 => R}, #{1.0 => R}};
        4 -> {#{a => 1, b => R+1}, #{a => 1.0, b => R}};
        5 -> {#{#{R => 1} => 0}, #{#{R => 1.0} => 1}};
        6 -> {#{a => <<1,2,3>>}, maps:from_list([{a, binary:copy(<<1,2,3>>)}])};
        7 -> {#{rev_atom(0) => R+1, rev_atom(1) => R}, #{rev_atom(0) => R, rev_atom(1) => R+1}};
        8 -> {#{rev_atom(0) => R, rev_atom(3) => R+1}, #{rev_atom(1) => R, rev_atom(2) => R+1}};
        Kind -> maps_pair(Kind, N, R)
    end.

maps_pair(_, 0, _) -> {#{}, #{}};
maps_pair(Kind, N, R) ->
    Ks = [case R rem 3 of 0 -> J; 1 -> rev_atom(J); 2 -> key(J, R) end
          || J <- lists:seq(1,N)],
    Entries = lists:zip(Ks, lists:seq(R+1,R+N)),
    A = maps:from_list(Entries),
    K = lists:last(Ks),
    J = lists:nth(1 + ((R bsr 12) rem N), Ks),
    case Kind of
        9 -> {A, maps:from_list(lists:reverse(Entries))};
        10 -> {A, A#{K := -1}};
        11 -> {A, (maps:remove(K, A))#{[] => R}};
        12 -> {A, A#{J := float(maps:get(J,A))}};
        13 -> {A, A#{J := -1, K := R+N+1}};
        14 -> {A, maps:remove(K, A)};
        15 -> {A#{K := #{1 => 1}}, A#{K := #{1 => 1.0}}};
        16 -> {A, (maps:remove(J, A))#{{new,R} => R, K => -1}};
        17 -> {X,Y} = binaries(R rem 301,R), {A#{K := X}, A#{K := Y}};
        18 -> {A, A#{J := key(R rem 40,R)}};
        19 -> {A#{K := [1, {R, 1}]}, A#{K := [1, {R, 2}]}}
    end.

binaries(N, R) ->
    X = binary:copy(<<(R band 255)>>, N),
    Y = case N of 0 -> <<1>>; _ -> <<(binary:part(X,0,N-1))/binary,(R bxor 1):8>> end,
    case (R bsr 12) rem 6 of
        0 -> {X, Y};
        1 -> {X, binary:part(<<0:64,X/binary,0:512>>, 8, N)};
        2 -> {X, unaligned(X,N)};
        3 -> {X, unaligned(Y,byte_size(Y))};
        4 -> {<<X/binary,1:3>>, <<X/binary,2:3>>};
        5 -> {<<X/binary,1:1>>, <<X/binary,1:1,0:1>>}
    end.

unaligned(X,N) ->
    <<_:3, B:N/binary, _:5>> = <<0:3,X/binary,0:5>>,
    B.

reductions() ->
    init(),
    [begin
         {A,B} = pair(I, I * 2371),
         [measure(F) || F <- [fun() -> A < B end, fun() -> A =:= B end,
                              fun() -> lists:member(A,[B,A]) end,
                              fun() -> lists:keyfind(A,1,[{B},{A}]) end,
                              fun() -> [A] -- [B] end, fun() -> lists:sort([B,A,B]) end]]
     end || I <- lists:seq(1,1000)],
    ok.

measure(F) ->
    {reductions, A} = process_info(self(), reductions),
    F(),
    {reductions, B} = process_info(self(), reductions),
    erlang:display(B-A).
