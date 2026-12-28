%% I3, I6, I7, I10 and I11. A fake kernel and controller hold transitions
%% open until the test has moved the actors and injected the selected frames.
-module(smp).
-export([main/0]).
-define(N,'peer@127.0.0.1').
-define(T,6000).

main() ->
    process_flag(trap_exit,true),
    try
        io:format("RESULT schedulers ~B~n",[erlang:system_info(schedulers)]),
        move_to(1),
        Parent = self(),
        K = spawn(fun() -> kernel(Parent) end),
        true = register(net_kernel,K),
        true = erlang:setnode('local@127.0.0.1',7),
        ok = net_kernel:monitor_nodes(true,#{connection_id=>true,node_type=>all}),
        pending(), pass(pending),
        handoff(), pass(handoff),
        unlinks(), pass(unlink),
        aliases(), pass(alias),
        spawns(), pass(spawn),
        shutdown(K), pass(kernel),
        halt(0)
    catch Class:Reason:Stack ->
        Lines = [proplists:get_value(line,L,0) || {?MODULE,_,_,L} <- Stack],
        io:format("RESULT failed ~p ~p ~w~n",[Class,kind(Reason),Lines]), halt(1)
    end.
kind({badmatch,X}) when is_tuple(X) -> {badmatch,element(1,X)};
kind(E) when is_atom(E) -> E;
kind(E) when is_tuple(E) -> element(1,E);
kind(_) -> other.
pass(Name) -> io:format("RESULT pass ~p~n",[Name]).
move_to(N) ->
    S = min(N,erlang:system_info(schedulers)),
    process_flag(scheduler,S),
    erlang:yield(),
    S = erlang:system_info(scheduler_id).
kernel(P) ->
    receive
        {auto_connect,?N,H} -> P ! {pending,H};
        {dist_ctrlr,_,?N,_} -> ok
    end, kernel(P).
ctrl(P) ->
    receive
        {dist,_,{2,_,_},[Bytes]} when byte_size(Bytes) =:= 65536 -> ok;
        {dist,H,C,D} -> P ! {wire,H,C,D};
        {input,H,C,D} ->
            Result = try erts_internal:bloom_input(H,C,D) catch error:badarg -> stale end,
            P ! {input,Result};
        {move,S} -> move_to(S), P ! moved
    end, ctrl(P).
open() ->
    H = erts_internal:new_connection(?N),
    P = self(), C = spawn(fun() -> ctrl(P) end),
    C ! {move,2}, receive moved -> ok after ?T -> error(move) end,
    H = erlang:setnode(?N,C,{1 bsl 32,9}),
    {Id,_} = H,
    receive {nodeup,?N,#{connection_id:=Id}} -> ok after ?T -> error(up) end,
    {C,H}.
close({C,{Id,_}}) ->
    exit(C,kill),
    receive {nodedown,?N,#{connection_id:=Id}} -> ok after ?T -> error(down) end.
remote() ->
    B = atom_to_binary(?N),
    binary_to_term(<<131,88,119,(byte_size(B)),B/binary,42:32,0:32,9:32>>).
foreign_ref() ->
    B = atom_to_binary(?N),
    binary_to_term(<<131,90,1:16,119,(byte_size(B)),B/binary,9:32,73:32>>).
input({C,H},Control,Data) ->
    C ! {input,H,Control,Data},
    receive {input,R} -> R after ?T -> error(input) end.
wire({_,H}) ->
    receive {wire,H,M,D} -> {M,D} after ?T -> error(wire) end.
next() -> receive M -> M after ?T -> error(missing) end.
quiet() -> receive {wire,_,Ctrl,_} -> error({{wire,element(1,Ctrl),kind(element(tuple_size(Ctrl),Ctrl))},extra}); V -> error({kind(V),extra}) after 50 -> ok end.
kill_wait(P) ->
    R = monitor(process,P), exit(P,kill),
    receive {'DOWN',R,process,P,killed} -> ok after ?T -> error(kill) end.

%% Both senders keep the same identity across turns on different schedulers.
race(Epoch) ->
    Parent = self(),
    Ps = [spawn_link(fun() ->
        move_to(S), Parent ! {ready,self()},
        receive go -> ok end,
        lists:foreach(fun(I) ->
            {echo,?N} ! {Epoch,S,I,binary:copy(<<I>>,4096)},
            move_to(1 + (S+I) rem 2)
        end,lists:seq(1,8)),
        Parent ! {sent,self(),erts_internal:new_connection(?N)},
        receive stop -> ok end
    end) || S <- [1,2]],
    [receive {ready,P} -> ok after ?T -> error(ready) end || P <- Ps],
    [P ! go || P <- Ps],
    H = receive {pending,V} -> V after ?T -> error(first) end,
    [receive {sent,P,H} -> unlink(P), P ! stop after ?T -> error(ids) end || P <- Ps],
    H.
pending() ->
    Old = race(old),
    true = erts_internal:abort_pending_connection(?N,Old),
    H = race(fresh), true = H =/= Old,
    false = erts_internal:abort_pending_connection(?N,Old),
    T = {_,H} = open(),
    Frames = [wire(T) || _ <- lists:seq(1,16)],
    lists:foreach(fun(S) ->
        Seq = [I || {{6,_,_,echo},[{fresh,J,I,B}]} <- Frames,
                     J =:= S, byte_size(B) =:= 4096],
        Seq = lists:seq(1,8)
    end,[1,2]),
    close(T), quiet().

barrier(Name) ->
    io:format("RESULT ~s~n",[Name]),
    wait_file(Name,600).
wait_file(_,0) -> error(barrier);
wait_file(Name,N) ->
    case file:read_file(Name) of
        {ok,<<>>} -> ok;
        {error,enoent} -> timer:sleep(10),wait_file(Name,N-1)
    end.
io_op(Op,S) -> erts_internal:bloom_tls(Op,S,0).
transfer(S,P) -> erts_internal:bloom_tls(6,S,P).
denied(F) -> try F(),error(stale_handle) catch error:badarg -> ok end.
retry(F,0) -> error({retry,erlang:fun_info(F,name)});
retry(F,N) ->
    case F() of again -> timer:sleep(2),retry(F,N-1); V -> V end.
handle_owner(Parent,Sched) ->
    move_to(Sched), Parent ! {ready,self()},
    receive {socket,S} ->
        move_to(3-Sched),
        Parent ! {usable,self(),io_op(2,S)},
        receive stop -> ok end
    end.
listener() ->
    {ok,L,_} = io_op(0,0),
    Cert = io_op(7,L), true = is_binary(Cert), L.
handoff() ->
    barrier("baseline"),
    Parent = self(),
    %% The registration belongs to the original process, the listener moves.
    Old = spawn(fun() ->
        move_to(1),
        {ok,{{L,tls},_,_}} = bloom_dist:listen(test,"127.0.0.1",tls),
        move_to(2), Parent ! {listener,L},
        receive {give,P} -> ok = transfer(L,P), denied(fun() -> io_op(5,L) end),
                           Parent ! given, receive stop -> ok end end
    end),
    L = receive {listener,F} -> F after ?T -> error(listener) end,
    barrier("registered"),
    New = spawn(fun() -> handle_owner(Parent,2) end),
    receive {ready,New} -> ok after ?T -> error(owner) end,
    Old ! {give,New}, given = next(), kill_wait(Old),
    New ! {socket,L}, {usable,New,again} = next(), kill_wait(New),
    %% Losing the recipient before transfer leaves the listener with us.
    Dead = spawn(fun() -> receive stop -> ok end end),
    L2 = listener(), kill_wait(Dead), denied(fun() -> transfer(L2,Dead) end),
    ok = io_op(5,L2), denied(fun() -> io_op(5,L2) end),
    %% Hold an actual TLS handshake open. End the setup process before
    %% transfer, then the controller immediately after activation.
    lists:foreach(fun(When) ->
        {ok,Listen,Port} = io_op(0,0), true = is_binary(io_op(7,Listen)),
        Setup = spawn(fun() ->
            move_to(1), {ok,S,_} = io_op(1,Port),
            1 = retry(fun() -> io_op(10,S) end,1000),
            move_to(2), again = io_op(8,S), Parent ! {started,S},
            receive {give,To} -> ok = transfer(S,To), Parent ! given, receive stop -> ok end end
        end),
        {ok,Accepted,_} = retry(fun() -> io_op(2,Listen) end,1000),
        {started,S} = next(),
        case When of
            before -> kill_wait(Setup);
            later ->
                T = {C,_} = open(), Setup ! {give,C}, given = next(),
                kill_wait(Setup), close(T)
        end,
        denied(fun() -> io_op(5,S) end),
        ok = io_op(5,Accepted), ok = io_op(5,Listen)
    end,[before,later]),
    barrier("retired"), quiet().

unlinks() ->
    T = {_,H} = open(), P = remote(), Me = self(),
    link(P), unlink(P), move_to(2), link(P),
    {{1,Me,P},[]} = wire(T), {{35,U,Me,P},[]} = wire(T), {{1,Me,P},[]} = wire(T),
    ok = input(T,{3,P,Me,stale},[]), {'EXIT',P,stale} = next(),
    close(T), quiet(),
    T2 = {C,_} = open(), move_to(1), link(P), {{1,Me,P},[]} = wire(T2),
    stale = input({C,H},{36,U,P,Me},[]),
    stale = input({C,H},{3,P,Me,stale},[]),
    ok = input(T2,{36,U,P,Me},[]),
    ok = input(T2,{3,P,Me,fresh},[]),
    {'EXIT',P,fresh} = next(), close(T2), quiet().

aliases() ->
    T = open(), P = remote(), Me = self(),
    %% A named watch keeps the resolved PID across replacement.
    R = foreign_ref(),
    Old = spawn(fun() -> receive stop -> ok end end), register(watched,Old),
    ok = input(T,{19,P,watched,R},[]), unregister(watched),
    New = spawn(fun() -> receive stop -> ok end end), register(watched,New),
    move_to(2), kill_wait(Old),
    {{21,watched,P,R,killed},[]} = wire(T), kill_wait(New), quiet(),
    Name = {watched,?N},
    A = monitor(process,Name,[{alias,reply_demonitor}]),
    {{19,Me,watched,A},[]} = wire(T),
    ok = input(T,{33,P,A},[reply]),
    ok = input(T,{21,watched,Me,A,gone},[]),
    reply = next(), false = demonitor(A,[flush,info]),
    receive {wire,_,{20,Me,watched,A},[]} -> ok after 50 -> ok end,
    move_to(1), B = monitor(process,Name),
    {{19,Me,watched,B},[]} = wire(T),
    ok = input(T,{21,watched,Me,B,original},[]),
    {'DOWN',B,process,Name,original} = next(),
    D = monitor(process,Name,[{alias,reply_demonitor}]),
    {{19,Me,watched,D},[]} = wire(T),
    {Ctrl,H} = T, Ctrl ! {input,H,{33,P,D},[late]},
    exit(Ctrl,kill), _ = demonitor(D,[flush,info]),
    receive {nodedown,?N,_} -> ok after ?T -> error(lost) end,
    receive {input,ok} -> ok after 0 -> ok end,
    receive late -> ok after 0 -> ok end, quiet().

spawns() ->
    T = open(), P = remote(), Me = self(),
    Tag = {rooted,make_ref(),binary:copy(<<55>>,8192)},
    Request = fun() -> spawn_request(?N,erlang,exit,[done],[link,monitor,{reply_tag,Tag}]) end,
    A = Request(), {{29,A,Me,_,_,_},[_]} = wire(T),
    move_to(2), true = erlang:spawn_request_abandon(A),
    ok = input(T,{31,A,Me,3,P},[]),
    {{3,Me,P,abandoned},[]} = wire(T), {{20,Me,P,A},[]} = wire(T),
    R = Request(), {{29,R,Me,_,_,_},[_]} = wire(T),
    move_to(1), erlang:garbage_collect(),
    ok = input(T,{31,R,Me,3,P},[]),
    ok = input(T,{3,P,Me,done},[]), ok = input(T,{21,P,Me,R,done},[]),
    {Tag,R,ok,P} = next(), {'EXIT',P,done} = next(), {'DOWN',R,process,P,done} = next(),
    %% OTP still treats the reference as a request until the spawn reply.
    B = spawn_request(?N,erlang,exit,[done],[monitor]),
    {{29,B,Me,_,_,_},[_]} = wire(T),
    move_to(2), false = demonitor(B,[flush,info]),
    ok = input(T,{31,B,Me,2,P},[]),
    {spawn_reply,B,ok,P} = next(),
    {monitors,Ms} = process_info(self(),monitors),
    true = lists:member({process,P},Ms),
    ok = input(T,{21,P,Me,B,done},[]),
    {'DOWN',B,process,P,done} = next(),
    %% A caller that dies cannot keep either half of the remote edge.
    Caller = spawn(fun() ->
        move_to(1), _ = monitor(process,P),
        Req = Request(), move_to(2), Me ! {asked,Req},
        receive stop -> ok end
    end),
    Ref = receive {asked,X} -> X after ?T -> error(caller) end,
    {{19,Caller,P,Watch},[]} = wire(T),
    {{29,Ref,Caller,_,_,_},[_]} = wire(T),
    Death = monitor(process,Caller), exit(Caller,kill),
    %% The independent monitor is removed after dist_leave records
    %% the reason. A local DOWN alone does not order these transitions.
    {{20,Caller,P,Watch},[]} = wire(T),
    ok = input(T,{31,Ref,Caller,3,P},[]),
    receive {'DOWN',Death,process,Caller,killed} -> ok after ?T -> error(kill) end,
    Cleanup = [{{3,Caller,P,killed},[]},{{20,Caller,P,Ref},[]}],
    true = lists:sort([wire(T),wire(T)]) =:= Cleanup,
    L = Request(), {{29,L,Me,_,_,_},[_]} = wire(T),
    move_to(1), erlang:garbage_collect(), close(T),
    {Tag,L,error,noconnection} = next(), quiet().

shutdown(K) ->
    T = {Ctrl,{Id,_}} = open(), Me = self(), P = remote(),
    link(P), R = monitor(process,P),
    {{1,Me,P},[]} = wire(T), {{19,Me,P,R},[]} = wire(T),
    Bin = binary:copy(<<56>>,65536),
    Send = spawn(fun() ->
        move_to(1), P ! Bin, Me ! sending,
        [begin move_to(1+I rem 2),P ! Bin end || I <- lists:seq(1,64)], Me ! sent
    end),
    Read = spawn(fun() ->
        move_to(2), Me ! reading,
        lists:foreach(fun(_) ->
            case nodes(connected,#{connection_id=>true,node_type=>true}) of
                [] -> ok;
                [{?N,#{connection_id:=Id,node_type:=hidden}}] -> ok
            end
        end,lists:seq(1,500)), Me ! read
    end),
    receive sending -> ok after ?T -> error(Send) end,
    receive reading -> ok after ?T -> error(Read) end,
    Local = node(),
    ControllerRef = monitor(process,Ctrl),
    move_to(1), exit(K,kill),
    receive {'DOWN',ControllerRef,process,Ctrl,killed} -> ok after ?T -> error(controller) end,
    receive sent -> ok after ?T -> error(send) end,
    receive read -> ok after ?T -> error(snapshot) end,
    {'EXIT',P,noconnection} = next(),
    {'DOWN',R,process,P,noconnection} = next(),
    {nodedown,?N,#{connection_id:=Id}} = next(),
    {nodedown,Local,#{connection_id:=undefined,node_type:=visible}} = next(),
    [] = nodes(connected), 'nonode@nohost' = node(), erlang:garbage_collect(), quiet().
