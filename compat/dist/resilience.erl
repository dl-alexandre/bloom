%% I3, I6, I7, I10, I11. Only acknowledged epochs have delivery assertions.
-module(resilience).
-export([client/1,server/1,announce/1]).
-define(S, 'server@127.0.0.1').
-define(DEST, {echo,?S}).
-define(T, (6000 * slow())).

server([Case]) ->
    dist_probe:init(server,Case),
    register(echo,self()),
    io:put_chars("READY\n"),
    echo(Case).

echo(Case) ->
    receive
        {echo,From,Msg} -> From ! {reply,self(),Msg}, echo(Case);
        {settle,From,Ref} ->
            ok = global:sync(),
            unlocked(500 * slow()),
            ok = erlang:send(From,{settled,Ref},[noconnect]),
            echo(Case);
        {audit,From} ->
            try
                case get(previous) of undefined -> ok; Prev -> retired(Prev) end,
                put(previous,ownership()),
                From ! audited
            catch _:_:Stack ->
                [{_,_,_,Loc}|_] = Stack,
                From ! {audit_failed,proplists:get_value(line,Loc,0)}
            end, echo(Case);
        {start,From} ->
            spawn(fun() ->
                process_flag(trap_exit,Case =:= cycle),
                register(target,self()), From ! {started,self()}, target(From)
            end), echo(Case);
        stop -> halt(0)
    end.

target(From) ->
    receive
        {'EXIT',From,noconnection} ->
            receive {survived,From} -> From ! survived after ?T -> error(reconnect) end,
            dist_probe:worker();
        {sync,From} -> From ! synced, target(From);
        {die,Reason} -> exit(Reason)
    end.

slow() -> list_to_integer(os:getenv("SLOW", "1")).

mark(Key) -> io:format("RESULT ~p~n",[Key]).
barrier(Key) ->
    mark(Key),
    wait(atom_to_list(Key),800 * slow()).
wait(_,0) -> error(barrier_timeout);
wait(Path,N) ->
    case file:read_file(Path) of
        {ok,<<>>} -> ok;
        {error,enoent} -> timer:sleep(10), wait(Path,N-1)
    end.

client([Case]) ->
    dist_probe:init(client,Case),
    process_flag(trap_exit,true),
    try
        ok = net_kernel:monitor_nodes(true,#{connection_id=>true}),
        run(Case),
        quiet(),
        mark(done), halt(0)
    catch _:Reason:Stack ->
        [{_,_,_,Loc}|_] = Stack,
        %% Report assertion values without logging arbitrary messages.
        What = case Reason of
            {badmatch,V} when V == ok; V == noconnect; V == true; V == false -> Reason;
            R when is_atom(R) -> R;
            _ -> other
        end,
        io:format("RESULT line ~B ~w~n",[proplists:get_value(line,Loc,0),What]), halt(1)
    end.

quiet() ->
    %% Keep failures attributable without emitting message contents.
    receive
        {nodeup,_,_} -> error(extra_nodeup);
        {nodedown,_,_} -> error(extra_nodedown);
        {'DOWN',_,_,_,_} -> error(extra_down);
        {'EXIT',_,_} -> error(extra_exit);
        {reply,_,_} -> error(extra_echo);
        {spawn_reply,_,_,_} -> error(extra_spawn);
        _ -> error(unexpected_signal)
    after 100 -> ok end.

up(Old) ->
    receive {nodeup,?S,#{connection_id:=Id}} when Id =/= Old ->
        [?S] = nodes(), Id
    after ?T -> error(nodeup) end.
lost(Id) ->
    receive {nodedown,?S,#{connection_id:=Id}} ->
        [] = nodes(),
        noconnect = erlang:send(?DEST,{echo,self(),unexpected},[noconnect])
    after ?T -> error(nodedown) end.

%% Catch any reply out of order, including duplicates from a previous epoch.
burst(Epoch,N,Size) ->
    Data = binary:copy(<<Epoch>>,Size),
    Seq = lists:seq(1,N),
    lists:foreach(fun(I) -> ?DEST ! {echo,self(),{Epoch,I,Data}} end,Seq),
    [P|_] = Peers = lists:map(fun(I) ->
        receive
            {reply,Q,{Epoch,I,Data}} -> Q;
            {reply,_,_} -> error(order)
        after ?T -> error(reply) end
    end,Seq),
    true = lists:all(fun(Q) -> Q =:= P end,Peers),
    ?DEST ! {echo,self(),{end_epoch,Epoch}},
    receive
        {reply,P,{end_epoch,Epoch}} -> P;
        {reply,_,_} -> error(duplicate)
    after ?T -> error(fence) end.

start() ->
    ?DEST ! {start,self()},
    receive {started,P} -> P after ?T -> error(start) end.

arm(P) ->
    true = link(P),
    M = monitor(process,P),
    N = monitor(process,{target,?S}),
    C = monitor(process,P),
    true = demonitor(C,[flush,info]),
    P ! {sync,self()},
    receive synced -> {M,N} after ?T -> error(sync) end.

edges(P,{M,N},Reason) ->
    receive {'EXIT',P,Reason} -> ok after ?T -> error(link) end,
    receive {'DOWN',M,process,P,Reason} -> ok after ?T -> error(pid) end,
    receive {'DOWN',N,process,{target,?S},Reason} -> ok after ?T -> error(name) end.

run(cycle) ->
    P = burst(1,32,128), Id = up(none), mark(initial),
    lists:foldl(fun(I,Old) ->
        W = start(), Watches = arm(W),
        true = erlang:disconnect_node(?S),
        edges(W,Watches,noconnection), lost(Old), quiet(), mark(cut),
        P = burst(I,64,512), New = up(Old), mark(rejoined),
        W ! {survived,self()},
        receive survived -> ok after ?T -> error(lost_target) end,
        true = link(W), true = unlink(W),
        true = link(W), true = unlink(W), true = link(W),
        Ref = monitor(process,W),
        W ! {die,{relinked,I}},
        receive {'EXIT',W,{relinked,I}} -> ok after ?T -> error(relink) end,
        receive {'DOWN',Ref,process,W,{relinked,I}} -> ok after ?T -> error(down) end,
        quiet(), mark(relinked), New
    end,Id,[2,3,4]);
run(restart) ->
    Old = burst(1,64,256), Id = up(none),
    W = start(), Watches = arm(W), mark(armed),
    ?DEST ! stop,
    edges(W,Watches,noconnection), lost(Id), quiet(), barrier(stopped),
    %% No server in EPMD. Force failed setup and wait for its completion.
    ?DEST ! {echo,self(),discard},
    R = monitor(process,?DEST),
    receive {'DOWN',R,process,?DEST,noconnection} -> ok after ?T -> error(absent) end,
    [] = nodes(), barrier(restart),
    New = burst(2,96,512), true = New =/= Old, up(Id), mark(fresh),
    Old ! {echo,self(),stale},
    Ref = monitor(process,W),
    receive {'DOWN',Ref,process,W,noproc} -> ok after ?T -> error(stale) end,
    New = burst(3,32,128), mark(stale),
    V = start(), true = W =/= V, Pair = arm(V),
    V ! {die,replaced}, edges(V,Pair,replaced), mark(replaced);
run(pending) ->
    burst(1,8,32), Id = up(none), W = start(), Pair = arm(W),
    barrier(freeze),
    Tag = {custom,make_ref(),binary:copy(<<42>>,512)},
    Requests = [spawn_request(?S,dist_probe,worker,[],[link,monitor,{reply_tag,Tag}])
                || _ <- lists:seq(1,8)],
    A = spawn_request(?S,dist_probe,worker,[],[monitor]),
    true = erlang:spawn_request_abandon(A),
    true = erlang:garbage_collect(), quiet(), mark(pending),
    lists:foreach(fun(R) ->
        receive {Tag,R,error,noconnection} -> ok after ?T -> error(request) end
    end,Requests),
    edges(W,Pair,noconnection), lost(Id), quiet(), barrier(replace),
    B = spawn_request(?S,erlang,exit,[replied],[monitor,{reply_tag,Tag}]),
    receive
        {Tag,B,ok,Child} ->
            receive {'DOWN',B,process,Child,replied} -> ok after ?T -> error(child) end;
        {'DOWN',B,_,_,_} -> error(early_down)
    after ?T -> error(recovery) end,
    up(Id), burst(2,32,256), mark(recovered);
run(deferred) ->
    burst(1,8,64), up(none), W = start(), Pair = arm(W),
    barrier(freeze),
    true = unlink(W), true = link(W),
    true = unlink(W), true = link(W),
    C = monitor(process,W), true = demonitor(C,[flush,info]),
    A = spawn_request(?S,?MODULE,announce,[self()],[monitor]),
    true = erlang:spawn_request_abandon(A),
    Tag = {late,make_ref(),binary:copy(<<81>>,512)},
    R = spawn_request(?S,dist_probe,worker,[],[link,monitor,{reply_tag,Tag}]),
    true = erlang:garbage_collect(), quiet(), mark(resume),
    receive {announced,Child} -> Child ! {die,normal} after ?T -> error(abandoned) end,
    mark(abandoned),
    receive
        {Tag,R,ok,V} ->
            V ! {die,late},
            receive {'EXIT',V,late} -> ok after ?T -> error(late_link) end,
            receive {'DOWN',R,process,V,late} -> ok after ?T -> error(late_monitor) end
    after ?T -> error(late_reply) end,
    mark(reply),
    W ! {die,relinked}, edges(W,Pair,relinked), mark(relinked);
run(inflight) ->
    Old = burst(1,32,1024), Id = up(none),
    barrier(freeze),
    %% Deliberately unacknowledged. Never count these as delivered or retried.
    Payload = binary:copy(<<9>>,65536),
    [ok|_] = [erlang:send(?DEST,{echo,self(),{uncertain,I,Payload}},[nosuspend])
              || I <- lists:seq(1,128)],
    quiet(), mark(pending), lost(Id), barrier(replace),
    New = burst(2,96,1024), true = New =/= Old, up(Id), mark(fresh);
run(owners) ->
    Last = lists:foldl(fun(Which,Old) ->
        burst(Which,12,4096), Id = up(Old),
        State = ownership(), remote_audit(), mark(owned),
        W = start(), Pair = arm(W),
        case State of
            stock -> true = erlang:disconnect_node(?S);
            {Ctrl,Writer,_} -> true = exit(element(Which,{Writer,Ctrl}),kill)
        end,
        edges(W,Pair,noconnection), lost(Id), quiet(),
        retired(State), mark(lost), Id
    end,none,[1,2]),
    burst(3,12,4096), up(Last), ownership(), remote_audit(), mark(restored);
run(writers) ->
    Id = parallel_burst(1,none), mark(duplex),
    %% sync can return while the locker still has remote del_lock work.
    ok = global:sync(),
    Ref = make_ref(),
    ok = erlang:send(?DEST,{settle,self(),Ref},[noconnect]),
    receive {settled,Ref} -> ok after ?T -> error(settle) end,
    unlocked(500 * slow()),
    true = erlang:disconnect_node(?S), lost(Id), quiet(), mark(closed),
    parallel_burst(2,Id), mark(again).

unlocked(0) -> error(global_lock_timeout);
unlocked(N) ->
    case ets:member(global_locks,global) of
        false -> ok;
        true -> timer:sleep(2), unlocked(N-1)
    end.

announce(Parent) ->
    Parent ! {announced,self()}, dist_probe:worker().

parallel_burst(Epoch,Old) ->
    Parent = self(),
    Senders = [spawn_monitor(fun() ->
        receive go -> ok end,
        burst(10*Epoch+I,40,65536), quiet(), Parent ! {sent,self()}
    end) || I <- [1,2,3]],
    [P ! go || {P,_} <- Senders],
    Id = up(Old),
    lists:foreach(fun({P,M}) ->
        receive {sent,P} -> ok after 12000 * slow() -> error(sender) end,
        receive {'DOWN',M,process,P,normal} -> ok after ?T -> error(producer) end
    end,Senders), Id.

remote_audit() ->
    ?DEST ! {audit,self()},
    receive
        audited -> ok;
        {audit_failed,L} -> io:format("RESULT line ~B~n",[L]), error(remote)
    after ?T -> error(audit) end.

%% Inspect idle Bloom processes only. Stock uses its own native carrier.
ownership() ->
    case init:get_argument(proto_dist) of
        {ok,[["bloom"]]} ->
            Functions = [{P,process_info(P,current_function)} || P <- processes()],
            [Ctrl] = [P || {P,{current_function,{bloom_dist,loop,5}}} <- Functions],
            [Writer] = [P || {P,{current_function,{bloom_dist,writer,2}}} <- Functions],
            {links,Links} = process_info(Ctrl,links),
            true = lists:member(Writer,Links),
            [Socket] = [S || S <- erlang:ports(),
                             erlang:port_info(S,connected) =:= {connected,Ctrl}],
            {Ctrl,Writer,Socket};
        error -> stock
    end.

retired(stock) -> ok;
retired({Ctrl,Writer,Socket}) ->
    false = is_process_alive(Ctrl),
    false = is_process_alive(Writer),
    undefined = erlang:port_info(Socket).
