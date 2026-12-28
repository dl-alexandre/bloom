%% An already compiled caller sees tracing start and stop between receives.
-module(compiled_events).
-export([run/0]).

worker() ->
    receive
        {P, L, T, I} ->
            P ! {answer, length(L), element(I,T), L =:= T},
            worker();
        stop -> ok
    end.

round_trip(W) ->
    W ! {self(), [a,b,c], {four,five}, 2},
    receive {answer,3,five,false} -> ok end,
    Ref = erlang:trace_delivered(W),
    events(W, Ref, []).

events(W, Ref, Acc) ->
    receive
        {trace,W,call,{erlang,F,_}} -> events(W,Ref,[F|Acc]);
        {trace,W,'receive',{_,_,_,_}} -> events(W,Ref,[received|Acc]);
        {trace_delivered,W,Ref} -> lists:reverse(Acc)
    end.

run() ->
    W = spawn_link(fun worker/0),
    [] = round_trip(W),
    MFAs = [{erlang,length,1},{erlang,element,2},{erlang,'=:=',2}],
    [erlang:trace_pattern(MFA,true,[local]) || MFA <- MFAs],
    1 = erlang:trace(W,true,[call,'receive']),
    Seen = round_trip(W),
    [erlang:trace_pattern(MFA,false,[local]) || MFA <- MFAs],
    1 = erlang:trace(W,false,[all]),
    [] = round_trip(W),
    W ! stop,
    erlang:display({compiled,Seen}).
