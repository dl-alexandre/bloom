-module(table_identity).
-export([run/0]).
ref(N) ->
    Name = atom_to_binary(node()),
    binary_to_term(<<131,90,N:16,119,(byte_size(Name)),Name/binary,123:32,1:32,0:((N-1)*32)>>).
run() ->
    A = ref(1), B = ref(3),
    %% Exercise the hashed subtraction path with bare and nested keys.
    Keys = lists:seq(1,64),
    [] = ([A|Keys] -- (Keys ++ [B])),
    [] = ([{nested,A}|Keys] -- [{nested,B}|Keys]),
    T = ets:new(t,[bag]),
    ets:insert(T,[{k,A},{k,B}]),
    ets:insert(T,[{A,one},{B,one}]),
    ets:insert(T,[{nested,[A]},{nested,[B]}]),
    1 = length(ets:lookup(T,nested)),
    erlang:display({refs,A =:= B,length(ets:lookup(T,k)),length(ets:lookup(T,A)),
                    [A] -- [x,B] =:= [], map_size(#{A => a,B => b})}).
