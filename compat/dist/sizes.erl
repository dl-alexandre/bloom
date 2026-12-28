%% I6. A registered send has the same control in each direction. Measure
%% it with the sending pid, including the version byte but no atom cache.
-module(sizes).
-export([client/1, server/1]).

server([Case]) ->
    register(sink, self()),
    io:put_chars("READY\n"),
    receive {start, From} ->
        receive Data ->
            Size = byte_size(term_to_binary(Data)),
            true = Data =:= payload(Case, Size),
            From ! {received, Size},
            ok = erlang:send({sink, node(From)}, Data, [noconnect]),
            receive stop -> ok end
        end
    end.

client([Case]) ->
    register(sink, self()),
    Peer = list_to_atom("server@" ++ hd(tl(string:split(atom_to_list(node()), "@")))),
    true = net_kernel:connect_node(Peer),
    true = monitor_node(Peer, true),
    To = {sink, Peer},
    To ! {start, self()},
    Frame = case Case of over -> 16777217; _ -> 16777216 end,
    Limit = Frame - 1 - byte_size(term_to_binary({6, self(), '', sink})),
    Data = payload(Case, Limit),
    Size = byte_size(term_to_binary(Data)),
    true = Case =:= original orelse Size =:= Limit,
    Reply = erlang:send(To, Data, [noconnect]),
    io:format("RESULT sent ~p ~p~n", [Reply, Size]),
    receive
        {received, Size} ->
            io:put_chars("RESULT delivered\n"),
            receive
                Data -> io:put_chars("RESULT returned\n");
                {nodedown, Peer} -> io:put_chars("RESULT return_down\n")
            after 120000 -> io:put_chars("RESULT return_timeout\n") end;
        {nodedown, Peer} -> io:put_chars("RESULT down\n")
    after 120000 -> io:put_chars("RESULT timeout\n") end,
    halt().

payload(original, _) -> lists:duplicate(4194304, []);
payload(cells, Size) ->
    N = Size - 7,
    Nil = binary:copy(<<106>>, N),
    binary_to_term(<<131,108,N:32,Nil/binary,106>>);
payload(over, Size) -> payload(bytes, Size);
payload(bytes, Size) -> binary:copy(<<42>>, Size - 6);
payload(bits, Size) -> <<0:((Size - 8) * 8), 5:3>>;
payload(tree, Size) ->
    M = maps:from_list([{I, {[], I bsl 80}} || I <- lists:seq(1, 65536)]),
    Pad = Size - byte_size(term_to_binary({M, <<>>})),
    {M, binary:copy(<<1>>, Pad)}.
