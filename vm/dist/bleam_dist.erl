%% IPv4 distribution with a process controller. The OTP release supplies net_kernel,
%% auth, dist_util and the handshake record, just as for inet_tcp_dist.
-module(bleam_dist).
-define(CHUNK, 524288).
-include_lib("kernel/include/net_address.hrl").
-include_lib("kernel/include/dist_util.hrl").
-export([setopts/2,getopts/2]).
-export([address/0]).
-export([listen/2, listen/3, accept/1, accept_connection/5, setup/5, select/1, close/1]).
%% Support the former certificate options for one release.
argument(Key, Old) ->
    case init:get_argument(Key) of
        error -> init:get_argument(Old);
        Value -> Value
    end.

address() -> inet_tcp_dist:address().
setopts({L,tcp},Opts) -> inet_tcp_dist:setopts(L,Opts).
getopts({L,tcp},Opts) -> inet_tcp_dist:getopts(L,Opts).

address(Port,Protocol) ->
    #net_address{address={{127,0,0,1},Port},host="127.0.0.1",family=inet,protocol=Protocol}.

select(Node) -> inet_tcp_dist:select(Node).

tls_io(Op, S) -> erts_internal:bleam_tls(Op,S,0).
%% A port is always a stage 2 tcp_inet socket. Integer handles are
%% exclusively for the native TLS carrier.
transfer(S, Pid) when is_port(S) -> gen_tcp:controlling_process(S,Pid);
transfer(S, Pid) -> erts_internal:bleam_tls(6,S,Pid).
close({S,_}) -> close(S);
close(S) when is_port(S) -> gen_tcp:close(S);
close(S) -> erase({buffer,S}), tls_io(5,S).
options() -> [binary,{active,false},{packet,raw},{ip,{127,0,0,1}},{nodelay,true}].
connect(Port,tcp) ->
    {ok,S} = gen_tcp:connect({127,0,0,1},Port,options(),5000),
    S;
connect(Port,tls) ->
    case tls_io(1,Port) of
        {ok,S,_} -> connected(S,2500);
        error -> exit(connect_failed)
    end.

connected(_,0) -> exit(connect_timeout);
connected(S,N) ->
    case tls_io(10,S) of
        1 -> S;
        again -> pause(), connected(S,N-1);
        error -> exit(connect_failed)
    end.

write(_, <<>>) -> ok;
write(S, Bytes) when is_port(S) -> ok = gen_tcp:send(S,Bytes);
write(S, Bytes) ->
    case erts_internal:bleam_tls(4,S,Bytes) of
        again -> pause(), write(S, Bytes);
        error -> exit(tcp_closed);
        N when N > 0 -> <<_:N/binary,Rest/binary>> = Bytes, write(S, Rest)
    end.

pause() -> receive after 2 -> ok end.
buffer(S) -> case erase({buffer,S}) of undefined -> <<>>; B -> B end.
read(_, 0) -> <<>>;
read(S, N) when is_port(S) ->
    {ok,Bytes} = gen_tcp:recv(S,N,5000),
    Bytes;
read(S, N) -> read(S, N, buffer(S)).
read(S, N, B) when byte_size(B) >= N ->
    <<Part:N/binary,Rest/binary>> = B,
    put({buffer,S}, Rest),
    Part;
read(S, N, B) ->
    case tls_io(3,S) of
        again -> pause(), read(S,N,B);
        error -> exit(tcp_closed);
        More -> read(S,N,<<B/binary,More/binary>>)
    end.

packet(S, Data) ->
    B = iolist_to_binary(Data),
    write(S, <<(byte_size(B)):16,B/binary>>).

epmd() ->
    connect(case init:get_argument(epmd_port) of
                {ok,[[Port]|_]} -> list_to_integer(Port);
                error -> exit(missing_private_epmd)
            end,tcp).

%% ALIVE2_X_RESP carries a 32-bit creation. Registration lives as long
%% as the kernel's connection to epmd, independently of the accept loop.
%% Let the installed kernel choose the interface, port range, listener
%% options and EPMD module. Only framing belongs to this controller.
listen(Name,Host) ->
    case inet_tcp_dist:listen(Name,Host) of
        {ok,{L,Address,Creation}} ->
            {ok,{{L,tcp},Address,Creation}};
        Error -> Error
    end.
listen(Name,Host,tcp) -> listen(Name,Host);
listen(Name,"127.0.0.1",tls) ->
    Protocol = tls,
    {ok,L,Port} = tls_io(0,0),
    Cert = tls_io(7,L),
    true = is_binary(Cert),
    {ok,[[Path]]} = argument(bleam_public_cert, bloom_public_cert),
    ok = file:write_file(Path,Cert,[exclusive]),
    E = epmd(),
    B = atom_to_binary(Name),
    packet(E, <<120,Port:16,77,0,6:16,6:16,(byte_size(B)):16,B/binary,0:16>>),
    case read(E,2) of
        <<118,0>> -> <<C:32>> = read(E,4), {ok,{{L,Protocol},address(Port,Protocol),C}};
        <<121,0>> -> <<C:16>> = read(E,2), {ok,{{L,Protocol},address(Port,Protocol),C}};
        _ -> close(E), close(L), {error,duplicate_name}
    end;
listen(_,_,_) -> {error,eaddrnotavail}.

lookup(Node) ->
    [Name,_] = binary:split(atom_to_binary(Node),<<"@">>),
    E = epmd(),
    try
        packet(E, [122,Name]),
        case read(E,2) of
            <<119,0>> ->
                <<Port:16,_,0,High:16,Low:16,Len:16>> = read(E,10),
                true = High >= 6 andalso Low =< 6,
                true = read(E,Len) =:= Name,
                Port;
            _ -> exit(noport)
        end
    after close(E) end.

accept({L,Protocol}) ->
    K = self(),
    A = spawn_opt(fun() -> receive ready -> accept_loop(K,L,Protocol) end end,
                  [link,{priority,max}]),
    ok = transfer(L,A), A ! ready, A.

accept_socket(L) when is_port(L) ->
    {ok,S} = gen_tcp:accept(L),
    ok = inet:setopts(S,[binary,{packet,raw}]),
    {ok,S,0};
accept_socket(L) -> tls_io(2,L).

accept_loop(K,L,Protocol) ->
    case accept_socket(L) of
        again -> pause();
        {ok,S,_} ->
            K ! {accept,self(),{S,Protocol},inet,Protocol},
            receive
                {K,controller,P} ->
                    %% The setup timer may already have taken P down.
                    try transfer(S,P) of ok -> P ! ready; {error,_} -> close(S)
                    catch error:badarg -> close(S) end;
                {K,unsupported_protocol} -> close(S)
            end
    end,
    accept_loop(K,L,Protocol).

accept_connection(_,{S,Protocol},Me,Allowed,Timeout) ->
    K = self(),
    spawn_opt(fun() ->
        receive ready -> ok end,
        Timer = dist_util:start_timer(Timeout),
        case Protocol of tls -> 1 = negotiate(9,S); tcp -> ok end,
        H = handshake(K,S,Me,Timer,Protocol),
        dist_util:handshake_other_started(H#hs_data{allowed=Allowed})
    end,dist_util:net_ticker_spawn_options()).
negotiate(Op,S) ->
    case tls_io(Op,S) of
        again -> pause(), negotiate(Op,S);
        error -> exit(tls_failed);
        Value -> Value
    end.

setup(Node,Type,Me,Mode,Timeout) ->
    Protocol = case Mode of tls -> tls; _ -> tcp end,
    K = self(),
    spawn_opt(fun() ->
        Timer = dist_util:start_timer(Timeout),
        {S,Version} = case Protocol of
            tcp ->
                {#net_address{address={IP,Port}},Opts,V} =
                    inet_tcp_dist:fam_setup(inet,Node,Mode,fun inet_tcp:parse_address/1),
                dist_util:reset_timer(Timer),
                Raw = inet_tcp_dist:merge_options(Opts,[binary,{packet,raw}]),
                {ok,Socket} = gen_tcp:connect(IP,Port,Raw,Timeout),
                {Socket,V};
            tls -> {connect(lookup(Node),tls),6}
        end,
        case Protocol of
            tcp -> ok;
            tls ->
                {ok,[[Path]]} = argument(bleam_peer_cert, bloom_peer_cert),
                {ok,Expected} = file:read_file(Path),
                case negotiate(8,S) of
                    Expected when byte_size(Expected) > 0 -> ok;
                    _ -> exit(untrusted_peer)
                end
        end,
        H = handshake(K,S,Me,Timer,Protocol),
        dist_util:handshake_we_started(H#hs_data{other_node=Node,
                                                other_version=Version,request_type=Type})
    end,dist_util:net_ticker_spawn_options()).
handshake(K,S,Me,Timer,Protocol) ->
    Bits = case Protocol of tcp -> 16; tls -> 32 end,
    Ctrl = spawn_opt(fun() ->
        receive
            {start,Handle,B} when is_port(S) ->
                ok = erlang:dist_ctrl_input_handler(Handle,self()),
                false = erlang:dist_ctrl_set_opt(Handle,get_size,true),
                erlang:dist_ctrl_get_data_notification(Handle),
                Parent = self(),
                Writer = spawn_opt(fun() -> writer(S,monitor(process,Parent)) end,
                                   [link,{priority,max}]),
                %% Rearm once per bounded batch instead of once per read.
                %% Accept longer chunks for data after the handshake.
                ok = inet:setopts(S,[{buffer,1048576},{active,8}]),
                loop({S,Writer},Handle,B,0,0);
            {start,Handle,B} -> loop(S,Handle,B,0,0)
        end
    end,[link,{priority,max}]),
    Add = case Protocol of tcp -> 16#800000; tls -> 0 end,
    #hs_data{kernel_pid=K,this_node=Me,socket=S,timer=Timer,this_flags=0,add_flags=Add,
             f_send=fun(F,Data) ->
                 B = iolist_to_binary(Data),
                 write(F,<<(byte_size(B)):Bits,B/binary>>) end,
             f_recv=fun(F,0,_) ->
                  <<N:Bits>> = read(F,Bits div 8), true = N =< 65535, {ok,binary_to_list(read(F,N))} end,
             f_setopts_pre_nodeup=fun(F) when is_port(F) ->
                     inet:setopts(F,[inet_tcp_dist:nodelay()]);
                 (_) -> ok end,
             f_setopts_post_nodeup=fun(_) -> ok end,
             f_address=fun(F,N) when is_port(F) ->
                     {ok,Peer} = inet:peername(F),
                     {node,_,Host} = dist_util:split_node(N),
                     #net_address{address=Peer,host=Host,family=inet,protocol=tcp};
                 (_,_) -> address(0,Protocol) end,
             f_getll=fun(_) -> {ok,Ctrl} end,
             mf_setopts=fun inet_tcp_dist:setopts/2,
             mf_getopts=fun inet_tcp_dist:getopts/2,
             mf_tick=fun(_) -> Ctrl ! tick, ok end,
             mf_getstat=fun(F) when is_port(F) -> inet_tcp_dist:getstat(F);
                 (_) ->
                 Ctrl ! {stats,self()},
                 receive {Ctrl,Stats} -> Stats after 5000 -> {error,timeout} end end,
             f_handshake_complete=fun(_,_,Handle) ->
                 ok = transfer(S,Ctrl), Ctrl ! {start,Handle,buffer(S)}, ok end}.

%% PASS_THROUGH with independently versioned ETF control and payload.
%% Leave buffered bytes from the handshake in front of subsequent reads.
consume(H,{complete,N,Parts,Rest},R) ->
    packet(H,Parts,N),
    consume(H,Rest,R+1);
consume(H,<<N:32,Data:N/binary,Rest/binary>>,R) ->
    case Data of
        <<>> -> ok;
        <<112,C/binary>> ->
            {Control,Body} = erts_internal:bleam_decode(C),
            ok = erts_internal:bleam_input(H,Control,Body), release_frame(N);
        _ -> packet(H,[Data],N)
    end,
    consume(H,Rest,R+1);
consume(_,<<N:32,Data/binary>>,R) ->
    {{N-byte_size(Data),N,[Data]},R};
consume(_,B,R) -> {B,R}.

%% Keep only slices in the connection owner. Continuations count down
%% independently per sequence, and can be interspersed with plain sends.
packet(H,[<<112,_/binary>>|_]=Parts,N) -> deliver(H,Parts,N);
packet(H,[<<131,68,_/binary>>|_]=Parts,N) -> deliver(H,Parts,N);
packet(H,Parts,N) ->
    {Prefix,Rest} = split_bytes(min(18,N),Parts,[]),
    case iolist_to_binary(Prefix) of
        <<112,_/binary>> -> deliver(H,Parts,N);
        <<131,68,0,_/binary>> -> deliver(H,Parts,N);
        <<131,69,Seq:64,Id:64>> when Id > 0 ->
            undefined = get({fragments,Seq}),
            collect(H,Seq,Id,Parts,[],N);
        <<131,70,Seq:64,Id:64>> when Id > 0, N > 18 ->
            {Id,Prev,Size} = erase({fragments,Seq}),
            collect(H,Seq,Id,Rest,Prev,Size+N-18)
    end.

collect(H,_,1,Parts,Prev,Size) when Size =< 16#ffffffff ->
    deliver(H,lists:reverse(Prev,Parts),Size);
collect(_,Seq,Id,Parts,Prev,Size) when Id > 1, Size =< 16#ffffffff ->
    put({fragments,Seq},{Id-1,lists:reverse(Parts,Prev),Size}).

deliver(H,Parts,Size) ->
    {Control,Body} = erts_internal:bleam_decode_parts(Parts),
    ok = erts_internal:bleam_input(H,Control,Body),
    release_frame(Size).

split_bytes(0,Rest,Acc) -> {lists:reverse(Acc),Rest};
split_bytes(N,[{List}],Acc) ->
    {Bytes,Tail} = erts_internal:bleam_run(List,min(N,?CHUNK)),
    Rest = case Tail of [] -> []; _ -> [{Tail}] end,
    split_bytes(N,[Bytes|Rest],Acc);
split_bytes(N,[B|Rest],Acc) when byte_size(B) =< N ->
    split_bytes(N-byte_size(B),Rest,[B|Acc]);
split_bytes(N,[B|Rest],Acc) ->
    <<A:N/binary,Tail/binary>> = B,
    {lists:reverse([A|Acc]),[Tail|Rest]}.

%% Keep the length separate. Split any surplus into the next packet.
append({Left,N,Parts},More) when byte_size(More) < Left ->
    {Left-byte_size(More),N,[More|Parts]};
append({Left,N,Parts},More) ->
    <<Last:Left/binary,Rest/binary>> = More,
    {complete,N,lists:reverse(Parts,[Last]),Rest};
append(<<>>,More) -> More;
append(Header,More) -> <<Header/binary,More/binary>>.

%% A busy tcp_inet port may suspend a sender. Keep the socket owner
%% available to rearm counted active input while a linked writer drains
%% outbound frames in order. The monitor covers normal controller exit.
writer(S,Ref) ->
    receive
        {frame,Owner,Frame} ->
            Size = iolist_size(Frame),
            ok = gen_tcp:send(S,Frame),
            release_frame(Size),
            Owner ! {sent,self()},
            writer(S,Ref);
        {write,Bytes,_} -> ok = gen_tcp:send(S,Bytes), writer(S,Ref);
        {write,Bytes} -> writes(S,Ref,[Bytes],31,byte_size(Bytes));
        {'DOWN',Ref,process,_,_} -> ok
    end.

%% Take a bounded batch in arrival order, without waiting for more.
%% Only the controller sends writes, and its DOWN follows its last one.
writes(S,Ref,Frames,N,Size) when N > 0, Size < 65536 ->
    receive
        {write,B} -> writes(S,Ref,[B|Frames],N-1,Size+byte_size(B))
    after 0 ->
        writes(S,Ref,Frames,0,Size)
    end;
writes(S,Ref,Frames,_,_) ->
    ok = gen_tcp:send(S,lists:reverse(Frames)),
    writer(S,Ref).

flush({_,Writer}=Channel,H,Bytes,B,R,W) ->
    Writer ! {write,Bytes},
    loop(Channel,H,B,R,W+1);
%% OpenSSL reads and writes must remain on the same owner.

flush(S,H,<<>>,B,R,W) -> loop(S,H,B,R,W+1);
flush(S,H,Bytes,B,R,W) ->
    case erts_internal:bleam_tls(4,S,Bytes) of
        error -> exit(tcp_closed);
        again ->
            case tls_io(3,S) of
                error -> exit(tcp_closed);
                again -> pause(), flush(S,H,Bytes,B,R,W);
                More ->
                    {Next,Count} = consume(H,append(B,More),R),
                    flush(S,H,Bytes,Next,Count,W)
            end;
        N when N > 0 ->
            <<_:N/binary,Rest/binary>> = Bytes,
            flush(S,H,Rest,B,R,W)
    end.

%% Long-lived readers and writers may go idle with an entire frame still
%% in their old heap. Release large temporary binaries before waiting.
release_frame(Bytes) when Bytes >= 524288 -> erlang:garbage_collect();
release_frame(_) -> ok.

%% Only one large sequence is active on output. The writer acknowledges
%% each bounded send. The reader can drain input even when the port is busy.
output(H,Writer) ->
    case erts_internal:bleam_take(H,[]) of
        none -> erlang:dist_ctrl_get_data_notification(H);
        {Size,Frame} ->
            batch(H,Writer,[[<<Size:32>>|Frame]],Size+4,15);
        {Size,Frame,Sender,Control} ->
            Step = max(?CHUNK,Control),
            Id = (Size + Step - 1) div Step,
            fragment(Writer,Sender,Step,Size,Frame,Id,<<131,69,1:64,Id:64,0>>)
    end.

%% Coalesce only packets already in the queue. A large next item stays
%% charged until this batch has been handed to the socket.
batch(H,Writer,Acc,Size,Left) when Size < 1048576, Left > 0 ->
    case erts_internal:bleam_take(H,true) of
        none -> batch(H,Writer,Acc,Size,0);
        {N,Frame} -> batch(H,Writer,[[<<N:32>>|Frame]|Acc],Size+N+4,Left-1)
    end;
batch(_,Writer,Acc,Size,_) ->
    Writer ! {frame,self(),lists:reverse(Acc)}, release_frame(Size).

fragment(Writer,Sender,Step,Size,Frame,Id,Header) ->
    N = min(Step,Size),
    {Head,Rest} = split_bytes(N,Frame,[]),
    case Id of
        1 -> ok;
        _ -> put(sending,{Sender,Step,Size-N,Rest,Id-1})
    end,
    Writer ! {frame,self(),[<<(N+byte_size(Header)):32>>,Header|Head]},
    case Id of
        1 -> release_frame(?CHUNK);
        _ when Id rem 32 == 0 ->
            case Rest of
                [{_}] -> erlang:garbage_collect(self(),[{type,minor}]);
                [_,{_}] -> erlang:garbage_collect(self(),[{type,minor}]);
                _ -> ok
            end;
        _ -> ok
    end.

sent(H,Writer) ->
    case erase(sending) of
        undefined -> erlang:dist_ctrl_get_data_notification(H);
        {Sender,Step,Size,Frame,Id} ->
            case erts_internal:bleam_take(H,Sender) of
                none -> ok;
                {N,Short} -> Writer ! {write,[<<N:32>>|Short],N+4}
            end,
            fragment(Writer,Sender,Step,Size,Frame,Id,<<131,70,1:64,Id:64>>)
    end.

loop(S,H,Buffer,Read,W) ->
    {B,R} = consume(H,Buffer,Read),
    {Socket,Wait} = case S of {Port,_} -> {Port,infinity}; _ -> {undefined,0} end,
    receive
        {tcp,Socket,More} when is_port(Socket) ->
            loop(S,H,append(B,More),R,W);
        {tcp_passive,Socket} when is_port(Socket) ->
            ok = inet:setopts(Socket,[{active,8}]),
            loop(S,H,B,R,W);
        %% Stock uses the port itself as controller. EOF is a normal
        %% port exit, while a read error carries its own reason.
        {tcp_closed,Socket} -> exit(connection_closed);
        {tcp_error,Socket,Reason} -> exit(Reason);
        dist_data when is_port(Socket) ->
            {_,Output} = S,
            output(H,Output),
            loop(S,H,B,R,W+1);
        {sent,Output} when S =:= {Socket,Output} ->
            sent(H,Output),
            loop(S,H,B,R,W);
        {dist,H,Control,Body} ->
            Data = iolist_to_binary([112,term_to_binary(Control) |
                                     [term_to_binary(T) || T <- Body]]),
            flush(S,H,<<(byte_size(Data)):32,Data/binary>>,B,R,W);
        tick -> flush(S,H,<<0:32>>,B,R,W);
        {stats,P} -> P ! {self(),{ok,R,W,0}}, loop(S,H,B,R,W)
    after Wait ->
        case tls_io(3,S) of
            again -> pause(), loop(S,H,B,R,W);
            error -> exit(tcp_closed);
            More -> loop(S,H,append(B,More),R,W)
        end
    end.
