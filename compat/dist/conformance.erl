%% I3, I6, I7, I10, I11. Hold a single channel open in the local emulator.
%% The controller only talks to this process. There is no network listener.
-module(conformance).
-export([main/1]).
-define(N,'peer@127.0.0.1').
-define(F,16#d07075fbc).
-define(T,1800).
main([Engine,Case]) ->
    process_flag(trap_exit,true),
    put(engine,Engine),
    P = self(),
    case Case of
        local_events -> ok;
        creation_held -> ok;
        creation_wrap -> ok;
        creation_min -> ok;
        unnamed -> ok;
        kernel_owner ->
            {ok,_} = net_kernel:start('local@127.0.0.1',#{dist_listen => false});
        _ ->
            K = spawn(fun() -> kernel(P) end),
            true = register(net_kernel,K),
            true = erlang:setnode('local@127.0.0.1',7)
    end,
    try run(Case) of
        Result -> io:format("RESULT ~p ~w~n",[Case,Result]), halt()
    catch Class:Why:Stack ->
        Lines = [proplists:get_value(line,L,0) || {?MODULE,_,_,L} <- Stack],
        io:format("RESULT ~p ~p ~p ~w~n",[Case,Class,kind(Why),Lines]),halt(1)
    end.
kind(X) when is_atom(X) -> X;
kind(X) when is_tuple(X) -> element(1,X);
kind(_) -> other.
%% This stub acknowledges reservations only. It does not arbitrate owners.
kernel(P) ->
    process_flag(trap_exit,true),
    receive
        {'$gen_call',From,{passive_cnct,?N}} -> P ! {passive,From};
        {auto_connect,?N,H} -> P ! {pending,H};
        _ -> ok
    end, kernel(P).
pid(Creation) -> pid(?N,Creation).
pid(Node,Creation) ->
    B = atom_to_binary(Node),
    binary_to_term(<<131,88,119,(byte_size(B)),B/binary,42:32,0:32,Creation:32>>).
open() ->
    _ = erts_internal:new_connection(?N),
    activate().
activate() ->
    E = get(engine),
    C = spawn(fun() -> ctrl(E) end),
    H = erlang:setnode(?N,C,{?F,9}),
    {C,H}.
ctrl(E) ->
    receive
        {From,size,H} ->
            false = erlang:dist_ctrl_get_opt(H,get_size),
            false = erlang:dist_ctrl_set_opt(H,get_size,true),
            true = erlang:dist_ctrl_get_opt(H,get_size),
            {Size,Data} = erlang:dist_ctrl_get_data(H),
            Size = iolist_size(Data),
            From ! {sized,lists:all(fun is_binary/1,Data)};
        {From,subscribe,H} ->
            ok = erlang:dist_ctrl_input_handler(H,From),
            ok = erlang:dist_ctrl_get_data_notification(H),
            From ! subscribed,
            receive dist_data -> From ! {wire,pull(H,1)} after ?T -> error(notification) end;
        {From,read,H} -> From ! {wire,read(E,H)};
        {From,apply,H,Control,Data} ->
            Reply = try inject(E,H,Control,Data) catch error:badarg -> rejected; exit:_ -> rejected end,
            From ! {applied,Reply},
            %% The carrier stops when consume/3 cannot apply a control.
            case Reply of rejected -> exit(normal); _ -> ok end
    end, ctrl(E).
read(bloom,H) ->
    receive {dist,H,C,D} -> {C,D} after ?T -> none end;
read(stock,H) -> pull(H,300).
pull(_,0) -> none;
pull(H,N) ->
    case erlang:dist_ctrl_get_data(H) of
        none -> timer:sleep(3),pull(H,N-1);
        Iov ->
            decode_wire(iolist_to_binary(Iov),H,N)
    end.
%% Transcoding a pending unsupported spawn consumes a buffer locally.
decode_wire(<<>>,H,N) -> pull(H,N-1);
decode_wire(<<112,B/binary>>,_,_) ->
    {C,Used} = binary_to_term(B,[used]),
    <<_:Used/binary,Tail/binary>> = B,
    {C,case Tail of <<>> -> []; _ -> [binary_to_term(Tail)] end}.
wire(T) ->
    case packet(T) of {C,_} -> C; none -> none end.
packet({C,H}) ->
    C ! {self(),read,H},
    receive {wire,V} -> V after 2500 -> error(wire) end.
inject(bloom,H,C,D) when is_binary(D) ->
    B = iolist_to_binary([112,term_to_binary(C),D]),
    {<<>>,1} = bloom_dist:consume(H,<<(byte_size(B)):32,B/binary>>,0),ok;
inject(bloom,H,C,D) -> erts_internal:bloom_input(H,C,D);
inject(stock,H,C,D) ->
    Data = case D of [] -> <<>>; [X] -> term_to_binary(X); _ -> D end,
    erlang:dist_ctrl_put_data(H,iolist_to_binary([112,term_to_binary(C),Data])).
input({C,H},Control,Data) ->
    C ! {self(),apply,H,Control,Data},
    receive {applied,Result} -> Result after ?T -> stopped end.
reason(P) -> receive {'EXIT',P,R} -> R after 200 -> missing end.
foreign_ref() -> foreign_ref(?N,9).
foreign_ref(Node,Creation) ->
    B = atom_to_binary(Node),
    binary_to_term(<<131,90,1:16,119,(byte_size(B)),B/binary,Creation:32,73:32>>).

%% The real kernel arbitrates simultaneous setup. The two owners stand
%% in for handshakes. Neither needs a listener or a transport connection.
owner(Parent,E) ->
    K = whereis(net_kernel), link(K),
    K ! {self(),{accept_pending,node(),?N,hidden}},
    receive {K,{accept_pending,How}} -> Parent ! {self(),How} end,
    receive activate ->
        C = spawn(fun() -> ctrl(E) end),
        H = erlang:setnode(?N,C,{?F,9}),
        K ! {self(),{nodeup,?N,undefined,hidden,false}},
        receive {K,inserted,_} -> Parent ! {channel,C,H} end,
        receive stop -> ok end
    end.

run(busy_loss) ->
    {C,H} = open(),
    C ! {self(),subscribe,H},
    receive subscribed -> ok after ?T -> error(subscribe) end,
    {echo,?N} ! ping,
    receive {wire,_} -> ok after ?T -> error(output) end,
    undefined = erlang:system_monitor(self(),[busy_dist_port]),
    ok = erlang:send({echo,?N},binary:copy(<<1>>,2*1024*1024),[nosuspend]),
    Sender = self(),
    P = spawn(fun() -> Sender ! {done,erlang:send({echo,?N},x,[noconnect])} end),
    What = receive
        {monitor,P,busy_dist_port,Dest} -> {busy,Dest=:=C,Dest=:=?N};
        {done,Early} -> {early,Early}
    after ?T -> absent end,
    exit(C,kill),
    Released = receive {done,Result} -> Result after ?T -> absent end,
    {What,Released};
run(backpressure) ->
    {C,H} = open(),
    C ! {self(),subscribe,H},
    receive subscribed -> ok after ?T -> error(subscribe) end,
    {echo,?N} ! ping,
    receive {wire,_} -> ok after ?T -> error(output) end,
    %% No further reads. A second send must observe the busy queue.
    Bin = binary:copy(<<1>>,2*1024*1024),
    ok = erlang:send({echo,?N},Bin,[nosuspend]),
    erlang:send({echo,?N},ping,[nosuspend]);
run(sized) ->
    {C,H} = open(),
    {echo,?N} ! ping,
    C ! {self(),size,H},
    receive {sized,true} -> ok after ?T -> error(size) end;
run(channel) ->
    {C,H} = open(),
    C ! {self(),subscribe,H},
    receive subscribed -> ok after ?T -> error(subscribe) end,
    {echo,?N} ! ping,
    receive {wire,{{6,_,_,echo},[ping]}} -> ok after ?T -> error(output) end,
    ok = inject(stock,H,{2,'',self()},[pong]),
    receive pong -> ok after ?T -> error(input) end;
run(local_events) ->
    ok = net_kernel:monitor_nodes(true,#{connection_id=>true,node_type=>all,nodedown_reason=>true}),
    Name = 'local@127.0.0.1',
    K = spawn(fun() -> receive stop -> exit(no_network) end end),
    true = register(net_kernel,K),
    true = erlang:setnode(Name,7),
    Up = receive {nodeup,Name,Info} -> Info after ?T -> missing end,
    K ! stop,
    Down = receive {nodedown,Name,Why} -> Why after ?T -> missing end,
    {Up,Down,node()};
run(down_info) ->
    ok = net_kernel:monitor_nodes(true,[connection_id,nodedown_reason,{node_type,all}]),
    ok = net_kernel:monitor_nodes(true,#{nodedown_reason=>true,node_type=>all}),
    [begin
         {C,_} = open(),
         Up = receive {nodeup,?N,L} when is_list(L) -> L end,
         Id = proplists:get_value(connection_id,Up),
         exit(C,Reason),
         Down = receive {nodedown,?N,D} when is_list(D) -> D end,
         Map = receive {nodedown,?N,M} when is_map(M) -> M end,
         {[K || {K,_} <- Up],is_integer(Id),
          [case X of {connection_id,Id} -> id; _ -> X end || X <- Down],Map}
     end || Reason <- [{shutdown,maintenance},{shutdown,normal},{other,42}]];
run(passive) ->
    P = self(),
    [begin
         case Pending of true -> erts_internal:new_connection(?N); false -> ok end,
         Q = spawn(fun() ->
             true = erlang:monitor_node(?N,true,[allow_passive_connect]),
             P ! {returned,self()},
             receive {nodedown,?N} -> P ! {lost,self()} end
         end),
         receive
             {returned,Q} -> early;
             {passive,From} ->
                 C = case Pending of true -> element(1,activate()); false -> undefined end,
                 gen_server:reply(From,Pending),
                 receive {returned,Q} -> ok end,
                 case Pending of true -> exit(C,kill); false -> ok end,
                 receive {lost,Q} -> monitored after ?T -> missing end
         after ?T -> timeout end
     end || Pending <- [false,true]];
run(node_options) ->
    [try erlang:nodes(this,Opts) catch error:badarg -> badarg end ||
        Opts <- [#{bogus=>true},#{node_type=>false,connection_id=>false},
                 #{connection_id=>true,node_type=>false,bogus=>false}]];
run(kernel_shutdown) ->
    Local = node(),
    ok = net_kernel:monitor_nodes(true,#{node_type=>all,nodedown_reason=>true}),
    Controllers = [begin
        _ = erts_internal:new_connection(N),
        {C,M} = spawn_monitor(fun() ->
            process_flag(trap_exit,true),
            receive stop -> ok end
        end),
        _ = erlang:setnode(N,C,{?F,9}),
        {C,M}
    end || N <- [?N,'second@127.0.0.1']],
    _ = erts_internal:new_connection('pending@127.0.0.1'),
    exit(whereis(net_kernel),kill),
    Down = receive {nodedown,Local,Info} -> Info after ?T -> missing end,
    Alive = [is_process_alive(C) || {C,_} <- Controllers],
    Deaths = [receive {'DOWN',M,process,C,Why} -> Why after ?T -> missing end ||
              {C,M} <- Controllers],
    {Down,Alive,Deaths,node(),nodes(connected)};
run(spawn_unsupported) ->
    E = get(engine),
    Request = fun(Tag) ->
        spawn_request(?N,erlang,exit,[done],[monitor,{reply_tag,Tag}])
    end,
    Before = Request(before),
    receive {pending,_} -> ok after ?T -> error(pending) end,
    C = spawn(fun() -> ctrl(E) end),
    H = erlang:setnode(?N,C,{?F band bnot (1 bsl 32),9}),
    After = Request('after'),
    pid(9) ! marker,
    %% Pull a frame so stock transcodes the queue using the negotiated flags.
    First = case packet({C,H}) of {_,[marker]} -> marker; _ -> unexpected end,
    {First,[receive {Tag,R,error,Why} -> {Tag,Why,demonitor(R,[info])}
            after ?T -> missing end || {Tag,R} <- [{before,Before},{'after',After}]]};
run(creation_held) ->
    Kept = [pid(?N,C) || C <- [7,8,10]],
    K = spawn(fun() -> receive stop -> ok end end),
    true = register(net_kernel,K),
    true = erlang:setnode(?N,7),
    {erlang:system_info(creation),[P =:= binary_to_term(term_to_binary(P)) || P <- Kept]};
run(creation_wrap) ->
    Kept = [pid(?N,C) || C <- [16#ffffffff,4]],
    K = spawn(fun() -> receive stop -> ok end end),
    true = register(net_kernel,K),
    true = erlang:setnode(?N,16#ffffffff),
    {erlang:system_info(creation),[P =:= binary_to_term(term_to_binary(P)) || P <- Kept]};
run(creation_min) ->
    Kept = [pid(?N,C) || C <- [5]],
    K = spawn(fun() -> receive stop -> ok end end),
    true = register(net_kernel,K),
    true = erlang:setnode(?N,0),
    {erlang:system_info(creation),[P =:= binary_to_term(term_to_binary(P)) || P <- Kept]};
run(unnamed) ->
    try monitor(process,{worker,?N}) of _ -> accepted catch error:badarg -> badarg end;
run(previous_pid) ->
    Old = pid(node(),6),
    Send = erlang:send(Old,discard,[noconnect]),
    discard = Old ! discard,
    true = link(Old),
    M = monitor(process,Old,[{tag,old}]),
    Exit = reason(Old),
    Down = receive {old,M,process,Old,Why} -> Why after ?T -> missing end,
    {Q,Ref} = spawn_monitor(fun() ->
        Result = try link(Old) catch error:noproc -> noproc end,
        exit({caught,Result})
    end),
    Link = receive
        {'DOWN',Ref,process,Q,{caught,R}} -> R;
        {'DOWN',Ref,process,Q,R} -> {uncaught,R}
    after ?T -> missing end,
    {Send,Exit,Down,Link};
run(watch_ref) ->
    T = open(), P = pid(9), R = foreign_ref(?N,8),
    Q = spawn(fun() -> receive stop -> ok end end),
    ok = input(T,{19,P,Q,R},[]),
    ok = input(T,{20,P,Q,foreign_ref()},[]),
    ok = input(T,{20,P,Q,foreign_ref('other@127.0.0.1',8)},[]),
    Q ! stop,
    wire(T) =:= {21,Q,P,R,normal};
run(kernel_owner) ->
    Me = self(), E = get(engine),
    Start = fun() -> owner(Me,E) end,
    {Old,M} = spawn_monitor(Start),
    receive {Old,ok} -> ok after ?T -> error(old) end,
    {first,?N} ! one, {second,?N} ! two,
    New = spawn(Start),
    receive {New,ok_pending} -> ok after ?T -> error(replace) end,
    receive {'DOWN',M,process,Old,remarked} -> ok after ?T -> error(retire) end,
    {third,?N} ! three,
    New ! activate,
    T = receive {channel,C,H} -> {C,H} after ?T -> error(activate) end,
    [{{6,Me,_,first},[one]},{{6,Me,_,second},[two]},{{6,Me,_,third},[three]}] =
        [packet(T) || _ <- [1,2,3]],
    [first,second,third];
run(old_leader) ->
    T = open(), Old = pid(node(),6),
    Out = try group_leader(self(),Old) catch error:badarg -> badarg end,
    _ = input(T,{7,pid(9),Old},[]), {Out,outcome()};
run(Case) when Case == late_unlink; Case == late_dead ->
    T = open(), P = pid(8),
    Q = case Case of
        late_unlink -> link(P),unlink(P),self();
        late_dead ->
            {Child,M} = spawn_monitor(fun() -> link(P) end),
            receive {'DOWN',M,process,Child,normal} -> Child after ?T -> error(child) end
    end,
    {1,Q,P} = wire(T), _ = wire(T),
    _ = input(T,{3,P,Q,noproc},[]),{outcome(),reason(P)};
%% Running the controller and recipient in one process lets the second
%% link race signal handling. The Blood test forces that exact ordering.
run(queued_link) ->
    E = get(engine), P = pid(9), Me = self(),
    _ = erts_internal:new_connection(?N),
    H = erlang:setnode(?N,Me,{?F,9}),
    link(P), {{1,Me,P},[]} = read(E,H),
    ok = inject(E,H,{3,P,Me,original},[]), link(P),
    First = reason(P),
    case read(E,H) of
        {{1,Me,P},[]} -> ok = inject(E,H,{3,P,Me,noproc},[]),{First,reason(P)};
        none -> {First,none}
    end;
run(a1) ->
    To = {echo,?N},
    noconnect = erlang:send(To,zero,[noconnect]),
    To ! first,
    receive {pending,_} -> ok after ?T -> error(pending) end,
    Result = erlang:send(To,second,[noconnect]),
    T = open(), Me = self(),
    {{6,Me,_,echo},[first]} = packet(T),
    {Result,case packet(T) of {{6,Me,_,echo},[second]} -> queued; none -> absent end};
run(a2) ->
    T = open(), P = pid(8), link(P), {1,_,P} = wire(T),
    {input(T,{3,P,self(),noproc},[]),reason(P)};
run(Case) when Case == a3; Case == killed; Case == abandon ->
    T = open(), P = pid(9), Me = self(),
    {Caller,M} = spawn_monitor(fun() ->
        _ = monitor(process,P),
        R = spawn_request(?N,erlang,exit,[done],[link,monitor,{reply_tag,{tag,make_ref()}}]),
        case Case of abandon -> true = erlang:spawn_request_abandon(R); _ -> ok end,
        Me ! {asked,R}, receive stop -> ok end
    end),
    Ref = receive {asked,R} -> R after ?T -> error(asked) end,
    {19,Caller,P,Watch} = wire(T),
    {29,Ref,Caller,_,_,_} = wire(T),
    case Case of killed -> exit(Caller,kill); _ -> Caller ! stop end,
    %% The independent monitor is released by leave_edges after
    %% dist_leave has recorded the pending request and its reason.
    {20,Caller,P,Watch} = wire(T),
    ok = input(T,{31,Ref,Caller,3,P},[]),
    receive {'DOWN',M,process,Caller,_} -> ok after ?T -> error(caller) end,
    case {wire(T),wire(T)} of
        {{3,Caller,P,Why},{20,Caller,P,Ref}} -> Why;
        {{20,Caller,P,Ref},{3,Caller,P,Why}} -> Why;
        _ -> missing
    end;
run(a4) ->
    T = open(), P = pid(9), Me = self(),
    Q = spawn(fun() -> receive read -> Me ! {leader,group_leader()} end end),
    In = input(T,{7,P,Q},[]), Q ! read,
    Applied = receive {leader,L} -> L == P after ?T -> missing end,
    Out = try group_leader(Me,P) of true -> wire(T) == {7,Me,P} catch error:badarg -> badarg end,
    {In,Applied,Out};
run(a5) ->
    P = pid(9), {C,_} = open(), exit(C,kill), timer:sleep(100),
    false = lists:member(?N,nodes(connected)),
    Info = proplists:get_value(?N,nodes(known,#{node_type=>true,connection_id=>true})),
    {lists:member(node(P),nodes(known)),Info};
run(b1) ->
    T = open(), P = pid(9), Me = self(),
    link(P),unlink(P),link(P),
    {1,Me,P} = wire(T), {35,_,Me,P} = wire(T), {1,Me,P} = wire(T),
    ok = input(T,{3,P,Me,relinked},[]), reason(P);
run(cross) ->
    T = open(), P = pid(9), Me = self(),
    link(P),unlink(P),
    {1,Me,P} = wire(T), {35,U,Me,P} = wire(T),
    ok = input(T,{1,P,Me},[]),ok = input(T,{36,U,P,Me},[]),
    {links,L} = process_info(Me,links),lists:member(P,L);
%% Unlink before injection. The opposite enqueue/receipt ordering
%% needs the single-turn test in conformance_tests.blood.
run(b2) ->
    T = open(), P = pid(9), link(P), {1,_,P} = wire(T),
    unlink(P),ok = input(T,{3,P,self(),late},[]),reason(P);
%% Sequential reuse checks the current reservation only.
run(b3) ->
    X = erts_internal:new_connection(?N),
    true = erts_internal:abort_pending_connection(?N,X),
    Y = erts_internal:new_connection(?N),
    try activate() of {_,Y} -> adopted; _ -> other catch error:badarg -> rejected end;
%% A delayed caller adopts a new handle with the stub kernel.
%% Only kernel_owner tests replacement by net_kernel itself.
run(owners) ->
    Me = self(),
    E = get(engine), Setup = spawn(fun() ->
        put(engine,E), Me ! {old,erts_internal:new_connection(?N)},
        receive resume -> ok end,
        Me ! {late,try activate() of {_,H} -> H catch error:badarg -> rejected end}
    end),
    receive {old,X} -> true = erts_internal:abort_pending_connection(?N,X) end,
    Y = erts_internal:new_connection(?N), Setup ! resume,
    receive {late,Y} -> adopted; {late,Other} -> kind(Other) after ?T -> missing end;
run(produce) ->
    file:write_file(atom_to_list(get(engine)),term_to_binary(lists:duplicate(100,42),[local]));
run(foreign_local) ->
    T = open(), {ok,Bytes} = file:read_file(atom_to_list(get(engine))),
    _ = input(T,{2,'',self()},Bytes),outcome();
%% Round trip with fixed identity. interleave.py drives a reset
%% between reads in the separate Blood identity test.
run(b4) ->
    Pair = {self(),make_ref()},
    B = term_to_binary(Pair), {binary_to_term(B) == Pair,erlang:system_info(creation)};
run(compressed) ->
    T = open(), Bytes = term_to_binary(lists:duplicate(100,42),[compressed]),
    <<131,80,_/binary>> = Bytes,
    _ = input(T,{2,'',self()},Bytes),outcome();
run(unlink_max) ->
    T = open(), P = pid(9), Me = self(), Id = (1 bsl 64)-1,
    ok = input(T,{35,Id,P,Me},[]),
    wire(T) =:= {36,Id,Me,P};
run(Case) when Case == monitor_target; Case == monitor_pid ->
    T = open(), P = pid(9), Me = self(), Tag = {watch,make_ref()},
    M = monitor(process,P,[{tag,Tag}]), {19,Me,P,M} = wire(T),
    Field = case Case of monitor_target -> other; monitor_pid -> pid(8) end,
    ok = input(T,{21,Field,Me,M,done},[]),
    receive
        {Tag,M,process,{other,?N},done} -> name;
        {Tag,M,process,P,done} -> original;
        {Tag,M,process,Field,done} -> supplied
    after ?T -> missing end;
run(Case) when Case == spawn_flags; Case == spawn_loss ->
    T = {C,_} = open(), P = pid(9), Me = self(), Tag = {reply,make_ref()},
    R = spawn_request(?N,erlang,exit,[done],[monitor,{reply_tag,Tag}]),
    {29,R,Me,_,_,_} = wire(T),ok = input(T,{31,R,Me,0,P},[]),
    receive {Tag,R,ok,P} -> ok after ?T -> error(reply) end,
    Why = case Case of
        spawn_flags -> ok = input(T,{21,P,Me,R,done},[]),done;
        spawn_loss -> exit(C,kill),noconnection
    end,
    receive {'DOWN',R,process,P,Why} -> Why after ?T -> missing end;
run(Case) ->
    T = open(), P = pid(9), Me = self(),
    Third = pid('third@127.0.0.1',9), Old = pid(node(),6),
    {Control,Body} = case Case of
        alias_pid -> {{33,P,Me},[unexpected]};
        link_arity -> {{1,P,Me,extra},[]};
        unlink_large -> {{35,1 bsl 64,P,Me},[]};
        unlink_zero -> {{35,0,P,Me},[]};
        old_sender -> {{1,pid(8),Me},[]};
        old_exit2 -> {{8,pid(8),Me,normal},[]};
        old_unlink -> {{35,1,pid(8),Me},[]};
        unlink_old -> {{35,1,P,Old},[]};
        ack_old -> {{36,1,P,Old},[]};
        ack_zero -> {{36,0,P,Me},[]};
        old_monitor -> {{19,pid(8),Me,foreign_ref()},[]};
        down_remote_ref -> {{21,P,Me,foreign_ref(),done},[]};
        stale_ref_flags -> {{31,foreign_ref(node(),6),Me,1 bsl 27,P},[]};
        stale_parent -> {{31,invalid,Old,invalid,invalid},[]};
        spawn_other -> {{31,make_ref(),Me,0,Third},[]};
        spawn_old_ref -> {{31,foreign_ref(node(),6),Me,0,P},[]};
        spawn_max -> {{31,make_ref(),Me,(1 bsl 27)-1,P},[]};
        spawn_local -> {{31,make_ref(),Me,0,Me},[]};
        link_third -> {{1,P,Third},[]};
        link_old -> {{1,P,Old},[]};
        exit_third -> {{3,P,Third,done},[]};
        exit_old -> {{3,P,Old,done},[]};
        exit2_third -> {{8,P,Third,done},[]};
        exit2_old -> {{8,P,Old,done},[]};
        monitor_third -> {{19,P,Third,foreign_ref()},[]};
        demonitor_third -> {{20,P,Third,foreign_ref()},[]};
        monitor_old -> {{19,P,Old,foreign_ref()},[]};
        unlink_third -> {{35,1,P,Third},[]};
        ack_third -> {{36,1,P,Third},[]};
        monitor_local -> {{21,Me,Me,make_ref(),done},[]};
        monitor_old_watcher -> {{21,P,Old,make_ref(),done},[]};
        spawn_old -> {{31,make_ref(),Old,0,P},[]};
        spawn_module -> {{29,foreign_ref(),P,P,{42,exit,1},[]},[[done]]};
        spawn_function -> {{29,foreign_ref(),P,P,{erlang,42,1},[]},[[done]]};
        spawn_large ->
            R = spawn_request(?N,erlang,exit,[done],[monitor]),
            {29,R,Me,_,_,_} = wire(T),{{31,R,Me,1 bsl 27,P},[]}
    end,
    _ = input(T,Control,Body),
    case {Case,outcome()} of
        {link_old,open} -> wire(T) =:= {3,Old,P,noproc};
        {link_third,open} -> wire(T) =:= {3,Third,P,noproc};
        {spawn_module,open} -> element(5,wire(T));
        {spawn_function,open} -> element(5,wire(T));
        {_,Result} -> Result
    end.
outcome() ->
    timer:sleep(100),
    case lists:member(?N,nodes(connected)) of
        false -> closed;
        true -> receive {'DOWN',_,_,_,_} -> down; {spawn_reply,_,_,_} -> reply; unexpected -> delivered;
                        X when is_list(X) -> delivered after 0 -> open end
    end.
