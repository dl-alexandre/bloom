%% I13. Run the same code across batches of processes, collections and messages.
-module(migrate).
-export([start/0]).

walk([], S) -> S;
walk([<<J:16,_/binary>> = T | Rest], S) ->
    walk(Rest, S + binary:at(T,J)).

child(P,K,Data) ->
    Own = [<<2:16,K:8,I:8,0:2048>> || I <- lists:seq(1,144)],
    All = Data ++ Own,
    erlang:garbage_collect(),
    Result = lists:foldl(fun(I,S) ->
        erlang:yield(),
        case I rem 3 of 0 -> erlang:garbage_collect(); _ -> ok end,
        S + walk(All,0)
    end,0,lists:seq(1,8)),
    P ! {self(), Result}.

batch(K) ->
    P = self(),
    B = [<<2:16,I:8,K:8,0:2048>> || I <- lists:seq(1,144)],
    Workers = [spawn_link(fun() -> child(P,K+J,B) end) || J <- lists:seq(1,16)],
    erlang:display([receive {W,V} -> V end || W <- Workers]).

start() -> [batch(K) || K <- lists:seq(1,4)], 0.
