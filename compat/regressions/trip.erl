%% Run with erl -noshell -s trip run -s init stop. All peers are local.
-module(trip).
-export([run/0]).

pair(Opts) ->
    O = [binary,{active,false},{ip,{127,0,0,1}}|Opts],
    {ok,L} = gen_tcp:listen(0,O),
    {ok,P} = inet:port(L),
    {ok,C} = gen_tcp:connect({127,0,0,1},P,O,5000),
    {ok,A} = gen_tcp:accept(L,5000),
    ok = gen_tcp:close(L),
    {C,A}.

close({C,A}) ->
    ok = gen_tcp:close(C),
    ok = gen_tcp:close(A).

fds() ->
    timer:sleep(200),
    {ok,L} = file:list_dir("/proc/self/fd"),
    length(L).

run() ->
    process_flag(trap_exit,false),
    close(pair([])),
    io:format("start ~s~n",[os:getpid()]),
    _ = fds(),
    Before = fds(),
    Pairs = [pair([{packet,4}]) || _ <- lists:seq(1,100)],
    [ok = inet:setopts(A,[{active,once}]) || {_,A} <- Pairs],
    io:format("idle ~s~n",[os:getpid()]),
    timer:sleep(4000),
    [ok = gen_tcp:send(C,<<I:32>>) || {I,{C,_}} <- lists:enumerate(Pairs)],
    [receive {tcp,A,<<I:32>>} -> ok after 5000 -> error(missing) end || {I,{_,A}} <- lists:enumerate(Pairs)],
    [ordered(C,A) || {C,A} <- Pairs],
    [close(P) || P <- Pairs],
    lengths(),
    vectors(),
    chunks(),
    waiting(),
    pressure(),
    P = {C,A} = pair([{nodelay,true}]),
    spawn_link(fun() -> rand:seed(exsss,{9,7,1}), echo(A,10000) end),
    rand:seed(exsss,{3,1,4}),
    [begin pause(), ok = gen_tcp:send(C,<<I:32>>), {ok,<<I:32>>} = gen_tcp:recv(C,4,5000) end || I <- lists:seq(1,10000)],
    close(P),
    After = fds(),
    io:format("100 connections, 10000 echoes, descriptors ~p ~p~n",[Before,After]),
    Before = After,
    receive M -> error({unexpected,M}) after 0 -> ok end.

pause() ->
    case rand:uniform(32) of 1 -> timer:sleep(rand:uniform(3)); _ -> ok end.

echo(_,0) -> ok;
echo(S,N) ->
    pause(),
    {ok,D} = gen_tcp:recv(S,4,5000),
    ok = gen_tcp:send(S,D),
    echo(S,N-1).

next() -> receive M -> M after 5000 -> error(missing) end.

ordered(C,A) ->
    ok = inet:setopts(A,[{active,2}]),
    [ok = gen_tcp:send(C,<<I>>) || I <- lists:seq(1,6)],
    {tcp,A,<<1>>} = next(),
    {tcp,A,<<2>>} = next(),
    {tcp_passive,A} = next(),
    {ok,<<3>>} = gen_tcp:recv(A,0,5000),
    ok = inet:setopts(A,[{active,once}]),
    {tcp,A,<<4>>} = next(),
    {ok,[{active,false}]} = inet:getopts(A,[active]),
    ok = inet:setopts(A,[{active,true}]),
    {tcp,A,<<5>>} = next(),
    {tcp,A,<<6>>} = next(),
    ok = inet:setopts(A,[{active,false}]).

%% Alternate short and long reads, then keep reading long ones with no length given.
lengths() ->
    P = {C,A} = pair([{buffer,65536}]),
    [begin
        D = binary:copy(<<N:32>>,N),
        ok = gen_tcp:send(C,D),
        D = read_all(A,byte_size(D),<<>>)
    end || N <- [1,5000,1,5000,5001,5002,5003,1]],
    close(P).

read_all(_,0,Acc) -> Acc;
read_all(A,N,Acc) ->
    {ok,B} = gen_tcp:recv(A,0,5000),
    read_all(A,N-byte_size(B),<<Acc/binary,B/binary>>).

%% Keep a partial write queued after its caller has discarded the iolist.
vectors() ->
    P = {C,A} = pair([{sndbuf,4096}]),
    Ref = make_ref(),
    Me = self(),
    spawn_link(fun() ->
        Bytes = binary:copy(<<1,2,3,4>>,65536),
        <<_:3,Unaligned:256/binary,_/bitstring>> = Bytes,
        Data = [[0,[],[1,2]|Unaligned], [Bytes,<<>>,Bytes], [3|<<4>>]],
        ok = gen_tcp:send(C,Data),
        Me ! {Ref,Unaligned}
    end),
    receive
        {Ref,Part} ->
            B = binary:copy(<<1,2,3,4>>,65536),
            Expected = <<0,1,2,Part/binary,B/binary,B/binary,3,4>>,
            {ok,Expected} = gen_tcp:recv(A,byte_size(Expected),5000)
    after 5000 -> error(send)
    end,
    {error,einval} = gen_tcp:send(C,[<<1:1>>]),
    {error,einval} = gen_tcp:send(C,[1|2]),
    {error,timeout} = gen_tcp:recv(A,0,10),
    close(P).

chunks() ->
    P = {C,A} = pair([{exit_on_close,false}]),
    ok = gen_tcp:send(C,<<"ab">>),
    {error,timeout} = gen_tcp:recv(A,6,20),
    spawn_link(fun() -> [begin timer:sleep(5), ok = gen_tcp:send(C,<<X>>) end || X <- "cdef"] end),
    {ok,<<"abcdef">>} = gen_tcp:recv(A,6,5000),
    Big = binary:copy(<<42>>,1048576),
    ok = gen_tcp:send(C,Big),
    ok = gen_tcp:shutdown(C,write),
    {ok,Big} = gen_tcp:recv(A,byte_size(Big),5000),
    {error,closed} = gen_tcp:recv(A,0,5000),
    ok = gen_tcp:send(A,<<"back">>),
    {ok,<<"back">>} = gen_tcp:recv(C,4,5000),
    close(P).

waiting() ->
    P = {C,A} = pair([]),
    spawn_link(fun() -> timer:sleep(50), gen_tcp:close(C) end),
    {error,closed} = gen_tcp:recv(A,1,5000),
    close(P).

pressure() ->
    P = {C,_} = pair([{sndbuf,4096},{recbuf,4096},{send_timeout,100},{send_timeout_close,true}]),
    Big = binary:copy(<<1>>,2097152),
    ok = gen_tcp:send(C,Big),
    {error,timeout} = gen_tcp:send(C,Big),
    close(P).
