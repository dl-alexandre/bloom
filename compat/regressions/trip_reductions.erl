-module(trip_reductions).
-export([run/0]).
run() ->
    Opts = [binary,{active,false},{ip,{127,0,0,1}}],
    {ok,L} = gen_tcp:listen(0,Opts),
    {ok,P} = inet:port(L),
    {ok,C} = gen_tcp:connect({127,0,0,1},P,Opts,5000),
    {ok,A} = gen_tcp:accept(L,5000),
    Run = fun() ->
        ok = gen_tcp:send(C,[1,[2],<<3,4>>]),
        {ok,<<1,2,3,4>>} = gen_tcp:recv(A,4,5000)
    end,
    Run(),
    {reductions,R} = process_info(self(),reductions),
    [Run() || _ <- lists:seq(1,1000)],
    {reductions,T} = process_info(self(),reductions),
    io:format("caller ~p~n",[T-R]).
