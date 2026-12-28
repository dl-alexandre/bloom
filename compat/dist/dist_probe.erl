-module(dist_probe).
-export([init/2,server/1,client/1,worker/0,child/1]).
-define(S,'server@127.0.0.1').
init(Role,Case) ->
    %% Public synthetic fixtures only. No credentials from the host.
    Seed = case {Role,Case} of {client,wrong} -> node(); _ -> ?S end,
    true = erlang:set_cookie(list_to_atom(lists:reverse(atom_to_list(Seed)))).
server([Case]) ->
    init(server,Case),
    register(echo,self()),
    case Case of
        global -> yes = global:register_name(dist_echo,self());
        pg -> {ok,_} = pg:start_link(test_scope),ok = pg:join(test_scope,group,self());
        pubsub -> pubsub();
        _ -> ok
    end,
    io:put_chars("READY\n"),
    loop().
loop() -> receive
    halt_peer -> halt(0);
    {duplex,Target} ->
        Target ! {self(),ready}, burst(Target), receive_burst(Target), Target ! complete,loop();
    {ping,From} -> From ! {pong,self()},loop();
    {direct,From} -> From ! {ack,self()},loop();
    {start,From,Name} ->
        spawn(fun() -> register(Name,self()), From ! {started,self()}, worker() end),loop();
    {From,Data} -> From ! {self(),Data}, loop()
end.
result(Key,Val) -> io:format("RESULT ~p ~w~n",[Key,Val]).
client([Case]) ->
    init(client,Case),
    try run(Case),halt()
    catch C:_:S ->
        io:format("Probe failed ~p ~p~n",[C,[{M,F,L}||{M,F,_,L}<-S]]),
        halt(1)
    end.
run(tls) -> run(base);
run(untrusted) -> run(wrong);
run(wrong) ->
    result(reject,net_kernel:connect_node(?S)),result(nodes,nodes());
run(late) ->
    true = net_kernel:connect_node(?S),
    Missing = list_to_atom("missing@" ++ hd(tl(string:split(atom_to_list(?S),"@")))),
    Parent = self(),
    spawn(fun() ->
        [erpc:multicall([node(),Missing,?S],fun erlang:node/0,0)
         || _ <- lists:seq(1,1000)],
        %% Drain both connection paths before inspecting the fresh mailbox.
        erpc:multicall([Missing,?S],fun erlang:node/0,infinity),
        Parent ! process_info(self(),message_queue_len)
    end),
    receive {message_queue_len,N} -> result(extra,N) after 10000 -> error(timeout) end;
run(foreign_ref) ->
    R = erpc:call(?S,erlang,make_ref,[]),
    result(demonitor,try demonitor(R) catch error:badarg -> badarg end);
run(priority) ->
    P = spawn(?S,?MODULE,worker,[]),
    true = link(P,[priority]),
    result(link,process_info(self(),priority_messages)),
    [Port|_] = erpc:call(?S,erlang,ports,[]),
    result(port,try link(Port) catch error:badarg -> badarg end),
    unlink(P), P ! {die,normal},
    A = alias([priority]),
    self() ! ordinary,
    ok = erpc:call(?S,erlang,send,[A,urgent,[priority]]),
    result(order,[receive X when X == urgent; X == ordinary -> X after 2000 -> missing end
                  || _ <- [1,2]]),
    unalias(A);
run(pending) ->
    [_,Host] = string:split(atom_to_list(?S),"@"),
    Nodes = [list_to_atom("absent" ++ integer_to_list(I) ++ "@" ++ Host)
             || I <- lists:seq(1,8)],
    P = spawn_link(?S,?MODULE,worker,[]),
    [begin [ {sink,N} ! I || N <- Nodes ] end || I <- lists:seq(1,100)],
    %% Wait for every outstanding setup attempt before ending the kernel.
    [false = net_kernel:connect_node(N) || N <- Nodes],
    result(alive,erpc:call(?S,erlang,is_process_alive,[P])),
    unlink(P), P ! {die,normal};
run(bulk) ->
    true = net_kernel:connect_node(?S),
    Bin = binary:copy(<<42>>,4096),
    [{echo,?S} ! {self(),{I,Bin}} || I <- lists:seq(1,160)],
    [receive {_,{I,Bin}} -> ok after 5000 -> error(timeout) end || I <- lists:seq(1,160)],
    %% Keep each large echo outstanding across a controller collection.
    Large = binary:copy(<<27>>,1024*1024),
    [begin
         {echo,?S} ! {self(),{I,Large}},
         receive {_,{I,Large}} -> ok after 5000 -> error(timeout) end
     end || I <- lists:seq(1,8)],
    result(bulk,ok);
run(controller) ->
    true = net_kernel:connect_node(?S),
    result(controller,proplists:is_defined(?S,erlang:system_info(dist_ctrl)));
run(dynamic) ->
    result(before,maps:get(name_type,net_kernel:get_state())),
    true = net_kernel:connect_node(?S),
    result(assigned,node() =/= nonode@nohost andalso erpc:call(?S,erlang,node,[]) =:= ?S);
run(first_turn) ->
    true = net_kernel:connect_node(?S),
    Caller = self(),
    Start = fun() ->
        Parent = self(),
        Hog = fun() ->
            Parent ! ready,
            End = erlang:monotonic_time(millisecond) + 3000,
            (fun Loop() ->
                 receive stop -> ok
                 after 0 ->
                     case erlang:monotonic_time(millisecond) < End of
                         true -> Loop();
                         false -> Parent ! expired
                     end
                 end
             end)()
        end,
        Busy = [spawn_opt(Hog,[{priority,high}])
                || _ <- lists:seq(1,erlang:system_info(schedulers_online))],
        [receive ready -> ok after 4000 -> error(start) end || _ <- Busy],
        spawn_opt(fun() -> Parent ! first end,[{priority,max}]),
        Which = receive X -> X after 4000 -> timeout end,
        [P ! stop || P <- Busy],
        Caller ! {first_turn,Which}
    end,
    spawn_opt(?S,erlang,apply,[Start,[]],[{priority,max}]),
    receive {first_turn,Value} -> result(first,Value) after 10000 -> error(timeout) end;
run(base) ->
    result(node,node()),
    result(no_connect,erlang:send({echo,?S},x,[noconnect])),
    ok = net_kernel:monitor_nodes(true,#{connection_id=>true,node_type=>all,nodedown_reason=>true}),
    result(connect,net_kernel:connect_node(?S)),
    result(nodes,nodes()),
    [{?S,#{connection_id:=Id,node_type:=visible}}] = nodes(connected,#{connection_id=>true,node_type=>true}),
    receive {nodeup,?S,#{connection_id:=Id,node_type:=visible}} -> result(up,ok) after 1500 -> result(up,timeout) end,
    X = {make_ref(),#{hello => [1,<<3:2>>|tail]},self(),1 bsl 120,-2.5,binary:copy(<<42>>,65537)},
    result(registered,erlang:send({echo,?S},{self(),X},[noconnect])),
    P = receive {Pid,X} -> result(etf,node(Pid)),Pid after 2500 -> error(etf_timeout) end,
    P ! {self(),hello},
    receive {P,hello} -> result(pid,ok) after 1500 -> result(pid,timeout) end,
    true = monitor_node(?S,true),
    result(disconnect,erlang:disconnect_node(?S)),
    receive {nodedown,?S} -> result(node_watch,ok) after 1500 -> result(node_watch,timeout) end,
    receive {nodedown,?S,#{connection_id:=Id,nodedown_reason:=R}} -> result(down,R) after 1500 -> result(down,timeout) end,
    result(after_disconnect,nodes()),
    timer:sleep(100),
    {echo,?S} ! {self(),again},
    receive {P,again} -> result(auto,ok) after 2500 -> result(auto,timeout) end;
run(spawn) ->
    process_flag(trap_exit,true),
    P = spawn(?S,?MODULE,child,[self()]),
    result(spawn,node(P)),
    L = group_leader(), Parent = self(),
    receive {P,L,Parent} -> result(identity,ok) after 2000 -> result(identity,timeout) end,
    P ! {die,normal},
    {Q,M} = spawn_monitor(?S,erlang,exit,[{instant,42}]),
    result(spawn_monitor,down(M,Q)),
    T = spawn_link(?S,erlang,exit,[from_child]),
    result(spawn_link,exited(T)),
    {A,B} = spawn_opt(?S,?MODULE,worker,[],[link,monitor]),
    A ! {die,combined},
    result(combined_link,exited(A)),
    result(combined_down,down(B,A)),
    Tag = make_ref(),
    Ref = spawn_request(?S,erlang,exit,[fast],[{reply_tag,Tag},{monitor,[{tag,Tag}]}]),
    receive {Tag,Ref,ok,Pid} ->
        receive {Tag,Ref,process,Pid,R} -> result(custom_reply,R) after 2000 -> result(custom_reply,timeout) end
    after 2000 -> result(reply,timeout) end,
    F = spawn(?S,fun() -> Parent ! {closure,self()} end),
    receive {closure,F} -> result(closure,ok) after 2000 -> result(closure,timeout) end;
run(absent) ->
    N = 'absent@127.0.0.1',
    monitor_node(N,true),
    R = monitor(process,{absent,N}),
    S = spawn_request(N,erlang,node,[],[monitor]),
    receive {nodedown,N} -> result(absent,down) after 2000 -> result(absent,timeout) end,
    result(missing_monitor,down(R,{absent,N})),
    receive {spawn_reply,S,error,E} -> result(missing_spawn,E) after 2000 -> result(missing_spawn,timeout) end;
run(global) ->
    true = net_kernel:connect_node(?S),
    ok = global:sync(),
    ok = wait(fun() -> is_pid(global:whereis_name(dist_echo)) end),
    P = global:whereis_name(dist_echo),
    result(global_name,node(P)),
    P = global:send(dist_echo,{self(),hi}),
    receive {P,hi} -> result(global_send,ok) after 2000 -> result(global_send,timeout) end,
    result(conflict,global:register_name(dist_echo,self())),
    result(lock,global:trans({lock,self()},fun() -> locked end,[node(),?S],1)),
    true = erlang:disconnect_node(?S),
    ok = wait(fun() -> global:whereis_name(dist_echo) == undefined end),
    result(global_lost,ok);
run(pg) ->
    {ok,_} = pg:start_link(test_scope),
    ok = pg:join(test_scope,group,self()),
    true = net_kernel:connect_node(?S),
    Members = fun() -> lists:sort([node(P) || P <- pg:get_members(test_scope,group)]) end,
    ok = wait(fun() -> length(Members()) == 2 end),
    result(pg,Members()),
    ok = pg:leave(test_scope,group,self()),
    result(pg_leave,Members()),
    true = erlang:disconnect_node(?S),
    ok = wait(fun() -> Members() == [] end),
    result(pg_lost,Members());
run(pubsub) ->
    pubsub(),
    true = net_kernel:connect_node(?S),
    ok = wait(fun() -> length(pg:get_members('Elixir.Phoenix.PubSub','Elixir.Probe.Adapter')) == 2 end),
    ok = 'Elixir.Phoenix.PubSub':broadcast('Elixir.Probe',<<"topic">>,{ping,self()}),
    receive {pong,Who} -> result(broadcast,node(Who)) after 2000 -> result(broadcast,timeout) end,
    ok = 'Elixir.Phoenix.PubSub':direct_broadcast(?S,'Elixir.Probe',<<"topic">>,{direct,self()}),
    receive {ack,Other} -> result(direct,node(Other)) after 2000 -> result(direct,timeout) end;
run(rpc) ->
    result(rpc,rpc:call(?S,erlang,node,[],3000)),
    result(erpc,erpc:call(?S,lists,reverse,[[1,2,3]],3000)),
    result(rpc_exit,rpc:call(?S,erlang,exit,[boom],3000)),
    result(erpc_exit,try erpc:call(?S,erlang,exit,[boom],3000) catch C:R -> {C,R} end),
    result(multi,erpc:multicall([node(),?S],erlang,node,[],3000)),
    result(anon,erpc:call(?S,fun() -> {node(),is_pid(self())} end,3000));
run(hidden) ->
    ok = net_kernel:monitor_nodes(true,#{node_type=>all}),
    result(hidden,net_kernel:hidden_connect_node(?S)),
    result(visible,nodes()),result(hidden_list,nodes(hidden)),
    receive {nodeup,?S,#{node_type:=T}} -> result(type,T) after 2000 -> result(type,timeout) end,
    true = monitor_node(?S,true),
    true = monitor_node(?S,false),
    result(detach,erlang:disconnect_node(?S)),
    receive {nodedown,?S} -> result(disabled,failed) after 150 -> result(disabled,ok) end;
run(crash) ->
    process_flag(trap_exit,true),
    ok = net_kernel:monitor_nodes(true,#{nodedown_reason=>true}),
    true = net_kernel:connect_node(?S),
    Parent = self(),
    P = start_peer(crash_target),
    {Q,Local} = spawn_monitor(fun() ->
        link(P), P ! {sync,self()},receive synced -> Parent ! armed end,
        receive never -> ok end
    end),
    receive armed -> ok after 2000 -> error(arm) end,
    link(P), M = monitor(process,P), true = monitor_node(?S,true),
    P ! {sync,self()},receive synced -> ok after 2000 -> error(sync) end,
    {echo,?S} ! halt_peer,
    result(exit_signal,exited(P)),
    result(down_signal,down(M,P)),
    result(untrapped,down(Local,Q)),
    receive {nodedown,?S,#{nodedown_reason:=R}} -> result(reason,R) after 2000 -> result(reason,timeout) end,
    receive {nodedown,?S} -> result(peer_lost,ok) after 2000 -> result(peer_lost,timeout) end,
    result(remaining,nodes());
run(order) ->
    %% I3, I6, I7 and I11. Queue a burst before the automatic handshake completes.
    lists:foreach(fun(I) -> {echo,?S} ! {self(),I} end, lists:seq(1,100)),
    Pids = [receive {P,I} -> {P,I} after 3000 -> error(order) end || _ <- lists:seq(1,100)],
    [{P,_}|_] = Pids,
    result(order,Pids == [{P,I} || I <- lists:seq(1,100)]),
    result(ping,net_adm:ping(?S)),
    A = alias([reply]),
    P ! {A,first},P ! {A,second},
    receive {P,first} -> result(alias,ok) after 2000 -> result(alias,timeout) end,
    receive {P,second} -> result(extra,failed) after 150 -> result(extra,none) end,
    W = start_peer(relink),
    true = link(W),true = unlink(W),true = link(W),
    process_flag(trap_exit,true),
    W ! {die,after_relink},
    result(relink,exited(W)),
    R = monitor(process,W),
    result(stale,down(R,W));
run(duplex) ->
    true = net_kernel:connect_node(?S),
    {echo,?S} ! {duplex,self()},
    receive {Server,ready} ->
        burst(Server), receive_burst(Server),
        receive complete -> result(duplex,ok) after 12000 -> error(duplex_timeout) end
    after 2000 -> error(ready_timeout) end;
run(tick) ->
    true = net_kernel:connect_node(?S),
    timer:sleep(5500),
    result(idle,nodes()),
    result(alive,net_adm:ping(?S));
run(edges) ->
    process_flag(trap_exit,true),
    true = net_kernel:connect_node(?S),
    P = start_peer(one),
    true = link(P),
    M = monitor(process,P),
    N = monitor(process,{one,?S}),
    Missing = monitor(process,{missing,?S}),
    result(missing,down(Missing,{missing,?S})),
    P ! {die,{test,42}},
    result(link_exit,exited(P)),
    result(pid_down,down(M,P)),
    result(name_down,down(N,{one,?S})),
    true = link(P),
    result(stale_link,exited(P)),
    Q = start_peer(two),
    true = link(Q),
    true = unlink(Q),
    D = monitor(process,Q),
    result(cancel,demonitor(D,[info,flush])),
    K = monitor(process,Q,[{tag,custom}]),
    exit(Q,kill),
    receive {custom,K,process,Q,X} -> result(kill,X) after 2000 -> result(kill,timeout) end,
    receive {'EXIT',Q,_} -> result(unlink,failed); {'DOWN',D,_,_,_} -> result(cancel,failed)
    after 80 -> result(unlink,ok) end,
    T = start_peer(three),
    true = link(T),
    W = monitor(process,T),
    T ! {sync,self()},
    receive synced -> ok after 2000 -> error(sync) end,
    result(disconnect,erlang:disconnect_node(?S)),
    result(link_lost,exited(T)),result(monitor_lost,down(W,T)),
    receive {'EXIT',T,_} -> result(extra,exit); {'DOWN',W,_,_,_} -> result(extra,down)
    after 80 -> result(extra,none) end.
start_peer(Name) ->
    {echo,?S} ! {start,self(),Name},
    receive {started,P} -> P after 2000 -> error(start) end.
worker() ->
    receive {die,R} -> exit(R); {sync,From} -> From ! synced, worker() end.
down(M,P) -> receive {'DOWN',M,process,P,R} -> R after 2000 -> timeout end.
exited(P) -> receive {'EXIT',P,R} -> R after 2000 -> timeout end.
child(From) ->
    {parent,Parent} = process_info(self(),parent),
    From ! {self(),group_leader(),Parent}, worker().

wait(F) -> wait(F,150).
wait(_,0) -> error(convergence_timeout);
wait(F,N) -> case F() of true -> ok; false -> timer:sleep(30),wait(F,N-1) end.
pubsub() ->
    {ok,_} = application:ensure_all_started(elixir),
    {ok,_} = 'Elixir.Phoenix.PubSub.Application':start(normal,[]),
    {ok,_} = 'Elixir.Phoenix.PubSub.Supervisor':start_link([{name,'Elixir.Probe'},{adapter,'Elixir.Phoenix.PubSub.PG2'}]),
    ok = 'Elixir.Phoenix.PubSub':subscribe('Elixir.Probe',<<"topic">>).


%% 8 MiB each way, in packets small enough to avoid fragmentation.
burst(Target) ->
    Payload = binary:copy(<<17>>,131072),
    lists:foreach(fun(I) -> Target ! {self(),I,Payload} end,lists:seq(1,64)).
receive_burst(From) ->
    Payload = binary:copy(<<17>>,131072),
    lists:foreach(fun(I) ->
        receive {From,J,Payload} -> I = J after 12000 -> error(burst_timeout) end
    end,lists:seq(1,64)).
