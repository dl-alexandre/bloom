%% I13. Require correct bytes on every dispatch. Count returns to a previous
%% scheduler only within an interval without a collection.
-module(bounce).
-export([run/0]).
gc_count() ->
    {garbage_collection,L} = process_info(self(),garbage_collection),
    {minor_gcs,N} = lists:keyfind(minor_gcs,1,L),
    N.
walk([],Sum) -> Sum;
walk([<<I:32,_/binary>>|T],Sum) -> walk(T,Sum+I).
start(P) ->
    K = [<<I:32,0:2016>> || I <- lists:seq(1,1024)],
    erlang:garbage_collect(),
    524800 = walk(K,0),
    P ! {ready,self()},
    loop(K,0,0,0,0,gc_count()).
loop(K,Last,Seen,M,B,G) ->
    receive
        {step,P,I} ->
            S = erlang:system_info(scheduler_id),
            Bit = 1 bsl S,
            <<I:32,_/binary>> = lists:nth(I,K),
            <<1:32,_/binary>> = hd(K),
            D = case Last /= 0 andalso Last /= S of true -> 1; false -> 0 end,
            R = case D == 1 andalso Seen band Bit /= 0 of true -> 1; false -> 0 end,
            P ! {ok,self()},
            loop(K,S,Seen bor Bit,M+D,B+R,G);
        {finish,P} ->
            Clean = (gc_count() == G),
            524800 = walk(K,0),
            P ! {done,self(),Clean,M,B}
    end.
run() ->
    P = self(),
    Workers = [spawn_link(fun() -> start(P) end) || _ <- lists:seq(1,100)],
    [receive {ready,W} -> ok end || W <- Workers],
    [begin
        [W ! {step,P,I} || W <- Workers],
        [receive {ok,W} -> ok end || W <- Workers]
    end || I <- lists:seq(2,33)],
    [W ! {finish,P} || W <- Workers],
    {Count,Moves,Returns} = lists:foldl(fun(W,{A,B,C}) ->
        receive
            {done,W,true,M,R} -> {A+1,B+M,C+R};
            {done,W,false,_,_} -> {A,B,C}
        end
    end,{0,0,0},Workers),
    io:format("bounce ok ~B ~B ~B~n",[Count,Moves,Returns]).
