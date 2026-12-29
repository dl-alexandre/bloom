%% I6 I7 I9 I11 I13. Closed model only. No ports or sockets.
-module(peer_load).
-export([direct_idle/0, direct_busy/0, poll_idle/0, poll_busy/0,
         strict_idle/0, strict_busy/0]).

direct_idle() -> handover(direct, 0).
direct_busy() -> handover(direct, 150).
poll_idle() -> handover(poll, 0).
poll_busy() -> handover(poll, 150).

%% Deliberately false assumption in the coalesced window.
strict_idle() -> strict(direct_idle()).
strict_busy() -> strict(direct_busy()).
strict({ok,data,closed}) -> ok;
strict({failed,data,closed}) -> error(peer_already_closed).

handover(Mode, Spins) ->
    1 = erlang:monotonic_time(millisecond),
    Parent = self(),
    Old = spawn_link(fun() -> server(Parent, Mode, Spins) end),
    Old ! {tcp,<<"hello">>},
    erlang:send_after(2, Old, go, [{abs,true}]),
    erlang:send_after(3, Parent, eof, [{abs,true}]),
    route(Old, open).

server(Parent, Mode, Spins) ->
    receive go -> ok end,
    Old = self(),
    {Worker,M} = spawn_monitor(fun() ->
        Old ! {ready,self()},
        load(Spins),
        receive stop -> ok end
    end),
    receive {ready,Worker} -> ok end,
    case Mode of
        direct -> ok;
        poll ->
            Parent ! {connected,Old},
            receive {owner,_} -> ok end
    end,
    Parent ! {transfer,Old},
    Reply = receive moved -> moved; refused -> refused end,
    Worker ! stop,
    receive
        {'DOWN',M,process,Worker,normal} -> ok;
        {'DOWN',M,process,Worker,_} -> error(worker_failed)
    end,
    case Reply of
        moved ->
            receive {tcp,_} = Data -> Parent ! Data after 0 -> error(no_data) end,
            empty(),
            Parent ! forwarded;
        refused ->
            A = input(),
            B = input(),
            empty(),
            Parent ! {failed,A,B}
    end.

%% Keep the same spawn, ready, stop and DOWN in both arms. A queued stop
%% cannot shorten the prescribed work. The clock only advances at idle.
load(0) -> ok;
load(N) ->
    receive unexpected -> error(worker_input) after 0 -> load(N-1) end.

route(Old, State) ->
    receive
        {connected,Old} ->
            Old ! {owner,State},
            route(Old, State);
        {transfer,Old} when State =:= open ->
            Old ! moved,
            receive forwarded -> ok end,
            receive eof -> self() ! tcp_closed end,
            A = input(),
            B = input(),
            empty(),
            {ok,A,B};
        eof when State =:= open ->
            Old ! tcp_closed,
            route(Old, closed);
        {transfer,Old} when State =:= closed ->
            Old ! refused,
            receive {failed,_,_} = Result -> empty(), Result end
    end.

input() ->
    receive
        {tcp,<<"hello">>} -> data;
        tcp_closed -> closed;
        _ -> error(unexpected_input)
    after 0 -> error(missing_input)
    end.

empty() -> receive _ -> error(extra_input) after 0 -> ok end.
