%% I7, I9. Keep a reference through owner death. Only DOWN can close it.
-module(socket_owners).
-export([start/0, run/1]).

start() -> run(1000).
run(N) ->
    lists:foreach(fun accept_round/1, lists:seq(1,N)),
    erlang:display({accept_closed,N}),
    lists:foreach(fun transfer_round/1, lists:seq(1,N)),
    erlang:display({transfer_closed,N}).

worker(Scheduler, F) ->
    spawn_opt(F, [monitor, {scheduler, Scheduler}]).

join({P,R}) ->
    receive
        {'DOWN',R,process,P,normal} -> ok;
        {'DOWN',R,process,P,Reason} -> error({worker,Reason})
    after 10000 -> error(worker_timeout)
    end.

accept_round(_) ->
    Parent = self(),
    {Owner,_} = M = worker(2, fun() ->
        {ok,L} = socket:open(inet,stream,tcp),
        ok = socket:bind(L,#{family=>inet,addr=>loopback,port=>0}),
        ok = socket:listen(L,5),
        {ok,Addr} = socket:sockname(L),
        Parent ! {self(),L,Addr},
        receive stop -> ok end
    end),
    receive {Owner,Listen,Address} ->
        Workers = [worker(I,fun() ->
            Parent ! {ready,self()},
            receive go -> ok end,
            case socket:accept(Listen,5000) of
                {ok,A} -> ok = socket:close(A);
                {error,closed} -> ok;
                Other -> error({accept,Other})
            end
        end) || I <- [3,4,5]],
        [receive {ready,P} -> ok end || {P,_} <- Workers],
        {ok,C} = socket:open(inet,stream,tcp),
        ok = socket:connect(C,Address,5000),
        [P ! go || {P,_} <- Workers],
        Owner ! stop,
        join(M),
        lists:foreach(fun join/1,Workers),
        closed(Listen,2000),
        ok = socket:close(C)
    after 10000 -> error(listen_timeout)
    end.

transfer_round(I) ->
    {ok,S} = socket:open(inet,stream,tcp),
    {New,_} = M = worker(2,fun() ->
        receive stop -> ok end,
        case I rem 2 of 0 -> erlang:yield(); _ -> ok end
    end),
    New ! stop,
    ok = socket:setopt(S,{otp,controlling_process},New),
    join(M),
    closed(S,2000).

closed(S,N) ->
    case socket:sockname(S) of
        {error,closed} -> ok;
        {ok,_} when N > 0 -> receive after 1 -> closed(S,N-1) end;
        Other -> error({still_open,Other})
    end.
